# Unit 3, step 1 — the done-bar rows on the shipped pair

2026-12-11, 2:30–3:05 PM ET. Tree `118cc688a50` (main), the shipped pair (builder `53e611a8919c290b`), the pinned
linux-x86_64 engine pack, 4 cores. No source was edited before these rows were taken. Every row here was run in this
session ("verified here") unless it says "cited".

The spec this serves is `docs/type-system/U3-effects-ownership.md` (§3 step 1, §5). The archaeology's probe files
(q-vol, the cell map, v1, v7, mb7) are in no tree this checkout reaches (`git log --all` over the 50-commit clone finds
none), so they are written again in `u3_rows.vs` from the shapes `docs/escape-analysis-ARCHAEOLOGY.md` and
`test/vs/escape_analysis_test.vs` name. Each rebuilt row is a new baseline, not the archaeology's row.

## 1. What was run

| what | command | log |
|---|---|---|
| ESC's own pins | `bin/vs test test/vs/escape_analysis_test.vs` | `VS-TEST: files=1 pass=1 fail=0 walled=0`, 2 m 03 s |
| the rebuilt rows, every group | `bin/vs run docs/receipts/2026-12-11-type-system-u3/u3_rows.vs all` | `rows-all.txt` (2:38–2:43 PM ET, load 0.57 at start) |
| the owned-cell gates and the scoreboard floors | `bin/vs run …/u3_rows.vs cell,sb` | `rows-cell-sb.txt` (2:46–2:51 PM ET, load 1.58 at start) |
| museum c16 | `bin/vs run test/perf/museum/c16-unshared-atom/<probe>.vs <n>` (no switch set) | `museum-c16.txt` (2:51–2:54 PM ET) |
| the in-place test, red | `VS_TEST_DIR=test/xfail/type-system/u3 bin/vs test -v u3_in_place`, then `bin/vs run test/xfail/type-system/u3/u3_in_place_test.vs` for its messages | `u3-in-place-red.txt` (2:57–2:58 PM ET) |
| the past-ESC shapes and their owned-cell hand gates | `bin/vs run …/u3_rows.vs past` | `rows-past.txt` (2:58–3:03 PM ET, load 1.19 at start) |

A row is `allocs@10000` (blocks allocated over 10,000 operations, `vs.core/start-alloc-tracking`; it does not depend on
load) and a wall time over a larger n taken after the allocation run. Allocation counts move a few percent between
runs of the constructor shape (88,424 and 93,864 in the two runs); every other repeated row repeats to the block.

## 2. The frame-local rows (the archaeology's)

| row | allocs / 10,000 | wall | archaeology (cited) |
|---|---|---|---|
| q-vol (a scalar volatile, 2 M writes) | 8 | under 1 ms | 9.94 s → 1.84 s; 9,871 → 9 allocs |
| r-vol (the same, captured) | 15,774 | 3,292 ms (1,646 ns a write) | — |
| q-cellmap (two scalar volatiles in a map, 2 M) | 12 | 17 ms (8 ns) | 17.48 s → 0.81 s; 9,653 → 14 allocs |
| v1 (a volatile holding a vector, carried loop, 1 M) | 345 | 351 ms (351 ns) | 15.4 → 12.6 s, "NOT FIRING" |
| v7 (the same through dotimes, 1 M) | 343 | 350 ms (350 ns) | 13.2 → 11.3 s, "NOT FIRING" |
| r-v7 (the same, captured) | 30,610 | 4,412 ms (4,412 ns) | — |
| mb7 (a cell map written through one helper, 1 M) | 345 | 154 ms (154 ns) | — |

The transient floor for 10,000 pushes is 343 blocks (`floor(transient)` below). So v1, v7 and mb7 fire on the shipped
pair: the cell's vector is built in place. The archaeology's v1 / v7 "no gain" rows are closed by `esc-zh-loop`, which
landed after it. Unit 3 has nothing to move on these rows; it must hold them.

## 3. modi's shape, and the hand gates

The shape is `test/xfail/type-system/u3/u3_cell_map_test.vs`'s: a constructor's map of three volatiles, helpers that
take the state first, a step that dispatches. 10,000 steps for the allocations, 300,000 for the wall.

| row | allocs / 10,000 steps | ns a step | what it is |
|---|---|---|---|
| modi-shape (constructor) | 88,424 · 93,864 | 14,505 · 14,423 | as modi writes it |
| modi-captured | 87,643 | 14,490 | the state captured by a closure |
| modi-literal | 87,646 | 14,608 | the state a map literal in the let |
| modi-literal-do | 120,990 | 10,630 | the literal, and `push*`'s two statements in a `do` |
| modi-vreset-persistent | 87,698 | 13,752 | as written, each `vswap!` spelled `(vreset! c (op @c …))` |
| H1-floor | 3,022 | 1,136 | every helper inlined by hand, cells as loop locals, transients |
| H1-persistent | 53,996 | 5,810 | the same with persistent vectors |
| H2-state-vector | 1,618,080 | 132,113 | THE STATE VECTOR as U3 §3 step 8 specified it, by hand |
| H3-spread | 144,294 | 11,963 | each instance takes and answers its cells' contents, persistent |
| H4-spread-owned | 59,729 | 3,837 | H3 with transients |
| H5-one-answer | 3,026 | 1,442 | H4 with no tuple: the step split by hand into one fn a collection |
| H6-owned-cell | 13,045 · 13,085 | 5,728 · 5,698 | the cells stay, each holds a transient, `conj` → `conj!` |
| H6b-owned-cell-vreset | 13,043 | 4,930 | H6 with the `vreset!` spelling |
| H7-owned-cell-literal | 13,038 | 5,929 | H6 with the state a literal in the let |

What the rows say:

1. **ESC does not touch modi's shape today.** Constructor, captured and literal allocate the same. The constructor is
   refused because `esc-sra-let` takes only a map literal (analyzer.vs:6583). The literal is refused too: `push*` has
   two body forms, and THE SEEN CALLEE reads a unit defn of exactly one body form (`f6-row-defn-parts`,
   analyzer.vs:10432), so the state is passed bare to `push*` and the let is refused. This is read from the source;
   the trace that would print it could not be taken (§7).
2. **Where ESC does take the let, it does not reach the floor.** `modi-literal-do` gives ESC the literal and only
   unit helpers. ESC rewrites it: the wall falls 26%, and the allocations rise 29% over the shape as written (the
   carried loop copies each vector's path on every step). The hand-inlined persistent form is 53,996 blocks; ESC's
   own output is 120,990. So "THE CONSTRUCTOR SEEN, then ESC's existing passes do the rest" does not hold for this
   shape.
3. **THE STATE VECTOR is rejected by its own hand gate.** Written exactly as the spec specified it, it allocates 18
   times what the shape allocates today and runs 9 times slower. Each call builds a state vector and each instance
   answers one by four `assoc`s; nothing carries the vector in a loop, so ZH never makes it a transient.
4. **Spreading the cells as parameters does not pass the test's pin.** H4 is the mechanical spread with owned
   contents: 59,729 blocks, which is not under half the captured twin's 87,643 (the tuples the instances answer). H5
   reaches the floor only because the step was split by hand into one function a collection, which no rewrite here
   does.
5. **THE OWNED CELL passes it.** The state stays the map of cells modi builds, every helper keeps its arity and its
   statements' order, and a cell whose every write is a linear update holds its collection as a transient. 13,045
   blocks against the captured twin's 87,643 (÷6.7) and 5.7 µs a step against 14.5 (÷2.5); with the `vreset!` spelling
   4.9 µs (÷2.9). The distance left to the floor (×4.3 blocks, ×4.3 wall) is the cells themselves and the calls.
6. **`vswap!` on a heap cell is slow by itself.** r-vol pays 1,646 ns and 1.6 blocks for each `(vswap! v + i)`.
   Spelling it out does not help while the content is persistent (row modi-vreset-persistent, −5%). This is a row for
   another lane, reported here because it bounds what any cell-keeping rewrite can reach.

Past ESC's reach, each equal to its captured twin today (10,000 calls), and each written by hand as THE OWNED CELL
would leave it (`rows-past.txt`; the as-written rows are from both runs):

| row | allocs | captured twin | owned cell, by hand | ns a call → by hand |
|---|---|---|---|---|
| q-loop-helper (the helper holds a loop) | 61,233 · 67,141 | 61,432 | 10,899 | 8,963 → 2,506 |
| q-deep (a chain six deep) | 30,805 · 30,609 | 30,684 | 425 | 4,577 → 1,265 |
| q-rec (a recursive helper) | 71,305 · 71,233 | 71,236 | 10,674 | 8,834 → 2,295 |

Each hand form is under half its twin (the test's pin): a sixth for the loop and the recursion, a seventieth for the
chain. The chain reaches the transient floor because ESC inlines its unit helpers once the cell holds a transient; the
other two keep one block a call, which the cell's `vreset!` of a helper's answer costs.

## 4. The in-place rows

| row | allocs / 10,000 | ns an op | what it is |
|---|---|---|---|
| floor(transient) | 343 | 317 | `conj!` by hand |
| lit-seed(ZH) | 343 | 338 | `(loop [v []] … (conj v i))`: ZH's own shape |
| build (the seed a `:fresh` user call) | 40,600 | 3,844 | `(loop [v (empty-acc)] …)` |
| build3 (the update through a user helper) | 34,402 | 3,377 | `(recur … (add3 v i))` |
| build3-hand | 343 | 279 | add3's body on a transient |
| supersede-user (`(put mm i)`) | 77,833 | 4,569 | a map updated through a user helper |
| supersede-core (`(assoc mm …)`) | 10,080 | 682 | the same update, written in the loop |
| drop-user | 20,007 | 823 | a fresh pair read by a user callee |
| drop-core | 30,007 | 1,233 | the same pair read by core calls |

## 5. The scoreboard's unit-3 rows beside their floors

PLAN §8 row 3 gives unit 3 the scoreboard rows vec-conj, map-assoc and vec-assoc ("in place when owned"). Each is
ZH's literal shape. Beside its hand transient floor:

| row | allocs / 10,000 | ns an op | hand floor |
|---|---|---|---|
| vec-conj | 343 | 346 | 343 blocks, 380 ns |
| map-assoc | 11,679 | 998 | 11,343 blocks, 794 ns |
| vec-assoc | 51 | 409 | 51 blocks, 406 ns |
| vec-conj through a user fn (`push1`) | 30,600 | 3,412 | — |
| map-assoc through a user fn (`put1000`) | 85,297 | 9,149 | — |

**The three rows are already in place on the shipped pair.** They allocate what the hand transient allocates. Their
distance from the JVM (×10.7, ×8.9, ×4.6 in the phase 0 receipt §3) is what the transient operation itself costs: the
floor rows cost the same. Ownership inference cannot move them. What it moves is the same update written through a
user function, which costs 10 times the wall and 7 to 89 times the blocks, and which the scoreboard has no row for.

str-concat (`(+ acc (count (str "k" i)))`) builds a string and drops it each turn; not building it is deforestation
(unit 5), not ownership. The stored-map2 / stored-record / stored-vec2 rows store each value into an atom the caller
passed in; the value must be built and stored, and the cost is the atom's write. Unit 3 expects no change on either.

## 6. Museum c16 and the red in-place test

Museum c16 on the shipped pair (each program's own `#museum` line; cited rows are `test/perf/museum/results.tsv:290-295`,
builder f7a16406d0478f27, 2026-11-30, before ESC landed):

| program | units | allocs | allocs a unit | ns a unit | cited allocs a unit (s / m) |
|---|---|---|---|---|---|
| atom_counter | 100,000 | 17 | 0.0002 | 9.8 | 8.34 |
| atom_counter | 1,000,000 | 17 | 0.00002 | 9.3 | 9.43 |
| atom_map_accum | 50,000 | 493,527 | 9.87 | 5,076 | 48.36 |
| atom_map_accum | 500,000 | 4,993,067 | 9.99 | 5,142 | 49.53 |
| atom_vec_conj | 100,000 | 102,527 | 1.03 | 294 | 10.95 |
| atom_vec_conj | 1,000,000 | 1,024,951 | 1.02 | 301 | 11.66 |

ESC already takes all three atoms (atom_counter's cell is gone: 17 blocks for a million swaps). What atom_map_accum
and atom_vec_conj still allocate is not a cell. Unit 3 claims no delta on c16; the rows are taken again on the probe
pair.

The in-place test on the shipped pair: `FAIL u3_in_place_test.vs (12 passed, 2 failed)`. The two that fail are the
allocation pins:

```
build 10000 allocs 40603 against the transient floor 6250
build3 10002 allocs 33941 against the transient floor 346
```

- **The two kept-bytes deftests already pass** (`drops-balance-through-a-user-callee`,
  `a-user-supersession-keeps-one-version`: at most 64 B kept an iteration). The tally balances a pair read by a user
  callee and a map superseded through a user helper today. So they are regression pins, and step 6 (L21 as a client)
  has no red row: on the rows here a user callee's drop is 20,007 blocks against the core spelling's 30,007.
- **The first deftest's floor reads 6,250, not 343.** Its `floor` is the first allocation-tracked call of the
  process; the same fn's second call (10,002 pushes) reads 346, and the probe's `floor(transient)` reads 343. Why the
  first tracked call allocates 5,900 more is not known. The pin as written is therefore 6,254 for `build`; the
  expected value below is the tighter one.

## 7. Blocked, with the exact command

- **The ESC trace over modi.vs** (spec step 1). `VS_ESC_TRACE=1 bin/vs run <file>` prints no trace line: the native
  front passes the compiler only the switches of `guest-env-args` (src/vs/main/build.vs:251), and `VS_ESC_TRACE` is
  not one. `VS_ESC_TRACE=1 bash scripts/vs-wasm-leg --cli compile <file> -o <out>` does pass `--env VS_ESC_TRACE=1`
  to wasmtime (seen in `ps`) and prints none either (0 lines in 1 m 35 s, rc 0). Two attempts, then read from the
  source instead: for modi itself the state's let is `F (assoc (new-fn …) :writes …)` (modi.vs:939), which is no map
  literal, so `esc-sra-let` never makes it a candidate (analyzer.vs:6583) and there is nothing to trace.
- **Whole modi over a 300-program slice.** The archaeology's `core/list-vs.txt` is not in this tree. A wall-clock
  row is only comparable on one box, so it is taken at step 10, before and after, in one session; it is not taken
  now.

## 8. What goes into the spec

The measured baselines and the expected deltas are written into U3 §5 in the same commit as this receipt, and step 8
changes from THE STATE VECTOR to THE OWNED CELL (finding 3 and 5 above). Step 6 is marked as having no red row. The
effect row's names do not change.

---

# Steps 2 and 3 — the effect rows and the ownership summaries in the source

2026-12-11, 3:50–5:00 PM ET. Tree: `ts/unit-3` at `33b8180c6` plus this commit's changes (main `118cc688a50` below it). Tools: the dev image
`src/vs/kernel/wasm/valuescript-dev.wasm` under `src/engine/aot/out/vs-embed-native` (THE SESSION), and the shipped
pair (builder `53e611a8919c290b`) under `bin/vs`. Every row below was run in this session ("verified here") unless it
says "cited".

## 9. The purity reference: `inferPurity` traps, so the gate is the reference

The red test compared the projection with `vs.macros/inferPurity`. Called from a user program on the shipped pair it
traps (`inferpurity-trap.txt`, 4:04:56 PM ET):

```
$ bin/vs run pi.vs        # (println "PI" (vs.macros/inferPurity (vs.reader/read-string "(+ 1 2)" nil) nil) …)
vs-mesh: crash: main trapped: wasm trap: wasm `unreachable` instruction executed
  0: program/flen  1: leg:host.property-get  2: vs.macros/-obj  3: vs.macros/readFusionFlags
  4: vs.macros/purity-infer  5: vs.macros/inferPurity  6: pi.vs:2:1 · form1                      rc=134
```

It traps in the dev-image session too (`unreachable`, the same call). `purity-infer` has no caller in `src/` but its
own recursion, so nothing ever ran it on wasm. The live gate is F1's `f1-purity`, so the table was measured against
it, a form a row, in the session (`f1-gate-rows.txt`): `(f1-purity form (f1-locals0) (nsc-new nil))` beside
`(eo-purity-of-form form)`.

| | forms | gate | projection |
|---|---|---|---|
| agree, pure | `(+ 1 2)` `(conj [] 1)` `(str "a" 1)` `(let [x 1] (* x x))` `(map inc [1 2])` `(mapv inc [1 2])` `(fn [x] (inc x))` `(quote (println 1))` | pure | pure |
| agree, impure | `(swap! a inc)` `(println 1)` `(do (prn 1) 2)` `(throw (ex-info "x" {}))` `(map println [1 2])` `(rand)` `(fn [x] (println x))` `(if (pos? 1) :a (vswap! v inc))` | impure | impure |
| agree, unknown | `(deref a)` `(foo 1)` `(fn [g] (g 1))` | unknown | unknown |
| differ | `(reduce + 0 (range 10))`, `(reduce + 0 [1 2])` | unknown | pure |
| differ | `(let [v (volatile! 0)] (vswap! v inc) @v)` | impure | pure |

The two differences are deliberate (spec §2.1): the row instantiates `reduce`'s fn argument where F1 does not read
it, and a cell the frame made and never let out is masked. The test's table is the nineteen agreeing rows;
`the-deliberate-differences` pins the other two. The deftest `purity-infer-answers-are-reproduced` is rewritten as
`the-gates-answers-are-reproduced`, with this reason in the file.

## 10. The deftests, in the dev-image session

The shipped pair does not carry the section, so `bin/vs test` cannot resolve its names; the section was loaded into
the dev image form by form, and each test file run there with `clojure.test`'s three macros rewritten to counting
defns (the assertions unchanged). The last run is a fresh session over the section exactly as committed
(`src/vs/analyzer.vs` lines 7550–9504, 212 forms), 4:31–4:34 PM ET, rc 0, 185 s, no E row, no X row, no trapped
part (`session-final.txt` has the command, the setup requests, the shims and the rows):

| file | deftest | passed | failed |
|---|---|---|---|
| `u3_effect_rows_test.vs` | `representative-rows` | 14 | 0 |
| | `cells-through-params-and-vars` | 5 | 0 |
| | `latent-rows-instantiate-at-the-call` | 6 | 0 |
| | `unknown-callees-are-any` | 8 | 0 |
| | `a-frame-local-cell-is-masked` | 6 | 0 |
| | `multi-arity-rows-are-per-arity` | 2 | 0 |
| | `the-gates-answers-are-reproduced` | 38 | 0 |
| | `the-deliberate-differences` | 4 | 0 |
| | `summary-lines-round-trip` | 36 | 0 |
| | `the-line-text-is-fixed` | 4 | 0 |
| | `the-intrinsic-roster` | 5 | 0 |
| `u3_ownership_test.vs` | `param-modes-and-results` | 8 | 0 |
| | `a-recursive-group-reaches-a-fixed-point` | 1 | 0 |
| | `binding-classes` | 9 | 0 |
| | `a-returned-binding-makes-a-fresh-result` | 1 | 0 |
| | `own-of-and-param-use` | 5 | 0 |
| | `every-fn-answers-clojures` | 6 | 0 |
| `u3_cell_map_test.vs` | `the-modi-state-is-local` | 9 | 0 |

167 assertions, 0 failed. The other deftests of `u3_cell_map_test.vs` and all of `u3_in_place_test.vs` measure what
the analyzer emits (steps 6 to 9) and were not run here; their state is §6's.

The modi shape's lines, from the same run (the test's own source, `modi-src`):

```
u3.cm/step        effect 2 alloc,read-cell,write-cell r:p0.depth r:p0.sk w:p0.code w:p0.depth w:p0.sk
                  own 2 b,s -> alias:0.code.@
u3.cm/modi-shape  effect 1 alloc,read-cell,write-cell          own 1 c -> fresh
u3.cm/new-st      effect 1 alloc                               own 1 c -> fresh
u3.cm/grew        effect 1 read-cell,write-cell r:p0.depth r:p0.sk w:p0.depth      own 1 b -> shared
```

`step` borrows the state and names every cell it reads and writes through it; the constructor answers a fresh map;
the frame that calls the constructor owns the state (`F` is `:local`). Those three facts are what THE OWNED CELL
(step 8) reads.

**What the session could not exercise, and how it was stood in for.** A session-compiled fn cannot call a
ground-served member: its name's row is a trip stub (`make-list` trapped, `vs.reader-host/sym` and
`vs.reader/make-reader` threw or trapped out of bounds). Three idioms of the section are the analyzer's own and call
such members; in the session each ran through a stand-in, and in a linked compiler each binds to the ground row
analyzer.vs's other callers already use:

| the section's idiom | where | the session's stand-in |
|---|---|---|
| `(make-list acc)` | `eo-call-unk`, `eo-thread`: a call form built to be walked | `(vs.macros/-make-list acc)` |
| `(vs.reader-host/sym name nil)` | the same two | `(vs.macros/-sym name)` |
| `(vs.reader/make-reader s nil)` / `(vs.reader/cursor-peek-byte rd i)` | `eo-str<?`: the byte order of `cell` entries (`wm-cursor`'s idiom, analyzer.vs `wm-leb`) | an ASCII table read with `subs` |

So the byte compare through the reader's cursor has not run. Its contract is the one `wm-leb` relies on (−1 past the
end, `<` and `-` on the raw byte); the first `vs test` on a pair that carries the section is its first run.

Mistakes on the way, each mine: a driver script edited while it ran (one run's output lost), two session runs
started at once, a namespace form ignored by the source run (every name came out `user/…`), the table kept across
source runs (a forward reference read an earlier run's summary), a cell's own root re-homed onto "escaped" (`emit!`
read `s,s`). Each was fixed at its producer and the run repeated; none is in the committed section.

## 11. The inference over the compiler's own files

`scan-rows.txt` (the first pass, 4:14–4:31 PM ET) and `scan-clean.txt` (the clean pass, below). Every top-level
definition of a file is noted in file order, with no analysis, as `vs-def-core`'s call would note it. The section
runs as session code, which is compiled with THE INLINER off, so a wall here compares only with another wall here.

**The clean pass** (one fresh session, 4:34–4:41 PM ET, rc 0, 394 s, no E row, no trapped part): the table is
emptied before each file; "off" is the section with `eo-intrinsic-class` redefined in the session to answer 0, "on"
is the section as committed (the twelve-row roster).

| file (tree `33b8180c6`) | definitions | arity entries | entries holding `any`, off → on | entries projecting "pure", off → on | calls read as an unknown callee, off → on | wall, on | slowest definition, on |
|---|---|---|---|---|---|---|---|
| `reader.vs` | 123 | 115 | 83 → 83 | 18 → 18 | 605 → 544 | 1.08 s | `vs-cond-read-select` 75 ms |
| `macros.vs` | 633 | 633 | 618 → 607 | 14 → 25 | 1,619 → 848 | 10.8 s | `expand-by-name` 370 ms |
| `analyzer.vs` | 1,599 | 1,519 | 1,435 → 1,311 | 78 → 181 | 18,260 → 10,586 | 40.5 s | `vs-analyze` 4.2 s |
| `core.vs` | 2,840 | 2,837 | 2,730 → 2,730 | 106 → 106 | 13,902 → 13,902 | 22.3 s | `prog-h-xfc-sum` 200 ms |
| `analyzer.vs` as edited (the section in it) | 1,808 | 1,698 | 1,392 | 234 | 10,753 | 122.0 s | `vs-analyze` 4.3 s |

What the rows say:

1. **No definition of the four files trapped the walk or ran past the session.** 5,195 definitions before the edit,
   5,404 with the section's own.
2. **The compiler's own rows are nearly all `any`.** Its bodies call kernel leaves by name. The twelve roster rows
   take 42% of analyzer.vs's unknown calls (18,260 → 10,586) and move 124 of its entries off `any`; they move nothing
   in core.vs, whose leaves are `rt-*` / `num-*` / `prog-h-*` (1,030 distinct names, none rostered). The census
   after the roster, analyzer.vs, most frequent first: `reader-accum-push` 1,142 · `make-list` 932 · `make-vector`
   837 · `reader-symbol-name` 773 · `reader-accum-new` 748 · `accumulator-2` 515 · `reader-symbol` 453 ·
   `accumulator-3` 411 · `sym` 385 · `reader-symbol-ns` 337 · `js-nth` 245 · `accumulator-4` 241. core.vs:
   `rt-nil` 1,183 · `rt-nil?` 928 · `rt-seqat` 791 · `rt-scat` 729 · `rt-accpush` 388 · `rt-passoc` 282 ·
   `num-add` 250 · `prog-h-throwable` 202 · `rt-vcount` 188 · `rt-accnew` 178. These are the roster's open rows.
3. **Cost.** analyzer.vs's 1,599 definitions took 40.5 s as session code, 25 ms a definition; `vs-analyze` alone
   4.2 s. The section's own 209 definitions added 81.5 s (122.0 − 40.5). They write the frame's atoms, so their
   rows carry many `g:` cell entries, and each entry is put in byte order through the compare that, in the session,
   is the ASCII-table stand-in (§10): a 95-step scan a byte. How much of the 81.5 s is the stand-in was not
   measured. No figure here is a price: the section has never run as compiled code.
4. **The same file twice gives the same row** (`reader.vs`, both `on` rows equal).

**A correction to the first pass** (`scan-rows.txt`). Its helper kept the table across scans and re-used a namespace
name, and it puts a `declare`d name in the namespace without noting it, so in a second scan of the same name a
forward call read the first scan's summary: `reader.vs` read `top=21` once and `top=24` otherwise. That is the scan
helper's defect (session-only code), not the section's: `eo-infer-source` and `eo-binding-classes` empty the table
for their run, and the call from `vs-def-core` will note a `(declare x)` as a boundary. The clean pass empties the
table per file; its rows equal the first pass's first-use rows, and the first pass's numbers are not used in the
spec.

## 12. Tier 1, the plan, the records

| what | command | result |
|---|---|---|
| tier 1, the section in the tree | `bash scripts/check-tier1` | `TIER1: GREEN`, 21 checks, rc 0 (4:26 PM ET with the section in; again 4:56 PM ET on the tree as committed) |
| the stale set | `bin/vs build --plan` | `VS-BUILD stale set: 209 records in 1 files` / `corpus src/vs/analyzer.vs 209`, rc 0, 57 s, 4:42:13 PM ET: the section's 209 definitions and no other record |
| the harvest | `bin/vs build` | rc 1, 11 min 10 s, ended 4:53:31 PM ET: `HARVEST: src/vs/analyzer.vs · minter 53e611a8919c290b · stale 1808 doubled 0`, `VS-BUILD RECORDS-CHECK: definitions 19641 · stale 1808 · doubled 0` (`harvest-red.txt`). `records/` restored afterwards; no record is in this commit |

The compiler lints (`check-compiler-lints`: arity, keyword identity, capture by symbol), `check-member-arity`,
`check-core-roster` and `check-mesh-hooks` are among tier 1's 21 checks and pass with the section in.

**What the harvest showed** (`harvest-red.txt`), verified here on a fresh `.work/vs-build`:

- **The section compiles under the shipped pair's builder.** The harvest session compiled all of analyzer.vs and
  left 209 new record directories, one for each definition of the section (179 `kind=1` fns, 30 `kind=2` defs), with
  0 E rows, 0 X rows and no trapped part. `eo-str<?`'s record names `vs.reader/make-reader` and
  `vs.reader/cursor-peek-byte` as its leaves, and no record carries a host-method leaf (THE LINK's DROP_HC rule).
- **The harvest cannot leave a clean tree at this pin, for any lane.** It rewrote all 1,808 records of the file, not
  the 209 stale ones, and wrote each without its `span` line, its `deps` file and its `built/` stamps, with
  file-absolute `pos` rows, and with the shipped pair as minter and no `cutoff=`; the records check then reads all
  1,808 stale. For an untouched definition (`f1-qname`) the module is byte-equal to the committed one — the output is
  reproduced, the provenance is not written. Why the harvest writes records in this shape is not known; nothing in
  this commit's files produces a record. Unit N's lane reports the same shape for core.vs on the same tree (cited:
  `origin/ts/unit-n`, `docs/receipts/2026-12-11-unit-n-baselines/README.md`: 10 min 16 s, exit 1, 2,840 records
  "unverified").
- **Nine untouched definitions are emitted differently by the shipped pair** than by the builder their records name
  (`agg-note-def!`, `cvw-shape`, `cvw-sub-let`, `lit-typed-fields`, `rv-ctor`, `rv-sub-let`, `sc-loop-site`,
  `tc-loop-site`, `vs-synth-variant-canon-fn`): each module gains one leaf, `vs.core/rt-vec-lit`. The other 1,590
  modules are byte-equal. The cause is not known and it is not this commit's: none of the nine is touched.

So this commit carries source, tests, spec and receipts, and no record. The 209 records are the next clean
harvest's or the landing's re-mint to write (`docs/procedure.md` §1 step 5); `bin/vs release cut` / `push` was not
run (it publishes to a store outside `ts/unit-3`).

## 13. Not done, and blocked

**Blocked, each with its command:**

- **The u3 files under `vs test`.** `VS_TEST_DIR=test/xfail/type-system/u3 bin/vs test -v u3_effect_rows` →
  `WALLED(run: form 196 vs.analyzer/eo-infer-source)`, `unresolved callees: 158 in 1 file(s)`,
  `VS-TEST: files=1 pass=0 fail=0 walled=1`, rc 1, 40 s, 4:56:10 PM ET (`u3-effect-rows-red.txt`). The shipped pair's
  analyzer has no `eo-*` member, so the file's first call of one trips. It turns green on the first pair linked from
  records that carry the section, and no earlier. (`bin/vs test test/xfail/type-system/u3/u3_effect_rows_test.vs`,
  the form `test/xfail/type-system/README.md` gives, matches no file: `VS-TEST: files=0 … (no .vs test file matched
  under …/test)`, rc 1.)
- **The harvest.** `bin/vs build` → rc 1, `stale 1808` (§12). Blocks: the 209 records, and so any pair linked from
  this branch's records tree carrying the section.
- **Steps 4, 6, 7, 8, 9** (the analyzer's own passes reading summaries): they are the analyzer's own compile, which
  THE SESSION does not reach, so they wait for the probe pair, which waits for unit 1's.

**Not done in steps 2 and 3, by decision (spec §3 says why for each):**

- the call of `eo-note-def!` from `vs-def-core` (the probe pair's change list, with step 4);
- the intrinsic roster past its twelve rows (the open rows are §11's census) — taken to 43 rows since, §14;
- `own-of`'s last-use answer and the `^:pure` / `^:impure` marks (steps 6 and 4);
- the summary transport into a record (step 5's second half: unit 1's).

**Tools used that are not product.** The session was driven by scratch scripts kept outside the tree (framing the
requests, reading the rows, rewriting `clojure.test` forms). Nothing of them is in the commit; the requests they
sent are in `session-final.txt`.

# Step 2, continued — the roster at 43 rows

2026-12-11, 6:24–6:50 PM ET. Tree: `ts/unit-3` at `0426dcbbfeb` (main `118cc688a50` below it). Source only: the
coordinator's message of ~6:20 PM ET holds `vs build` until main carries `4329607cdf1`
(`git merge-base --is-ancestor 4329607cdf1 origin/main` → rc 128, "Not a valid object name", 6:29 PM ET), so no
record was harvested and none is committed. Tools as in §9–§13: the dev image under `vs-embed-native` (THE SESSION).
Every row was run in this session.

## 14. The 31 new rows, their bases, and what they move

**What each row was declared from** (`eo-intrinsic-class`, analyzer.vs; a class is `eo-core-class`'s number):

| class | names | the kernel body read |
|---|---|---|
| 1, reads its arguments, a scalar out | `js-length`, `scope-form-count` | intern.vs:347, :188 ("== formCount"); ground rows program_runtime.vs:96632-96633 → `$fc` (:1837, a builder's length, a form's count, a vector's count) |
| 1 | `vs.reader-host/isList`, `vs.form-runtime/isList`, `vs.reader-host/isVector`, `vs.form-runtime/isVector`, `vs.reader-host/isSet`, `vs.analyzer/form-set?` | ground rows :96647-96651, :96660 → `$isls` / `$isvc` / `$isst` (:5505-5512): a type-key test |
| 2, a part of its first argument | `js-nth`, `polymorphic-nth`, `vs.reader/aget-slab` | intern.vs:190, :189 ("== formNth"); ground rows :96776, :96806 → `$jn` (:1925, a builder's or a vector's element) and `$fnth` (:1873) |
| 4, its first argument updated, the others stored in it | `reader-accum-push` as `vs.analyzer/`, `vs.reader/`, `vs.ir/` and `vs.kernel-collections/reader_accum_push` | exports :22018-22025 → `$accpush` (:20770): "the LINEAR push … the handle is rewritten in place and answered"; a sealed form gets a new builder, a kernel vector the persistent conj |
| 4 | `make-list` / `make-vector` as `vs.analyzer/`, `vs.reader/`, and `vs.form-runtime/makeList` / `makeVector` | ground rows :96625-96626, :96659, :96686-96688 → `$ml` / `$mv` (:1992-1995) → `form_from_vec` (:1953): a builder is sealed (`acc_seal` :20814, its data block itself when it is full, else a copy), a form of the same type key is answered as it is, any other operand's slots are copied into a new block |
| 6, a new block built from reads | `reader-accum-new` under the same four spellings | exports :22018-22024 → `$accnew` (:20759), "an empty builder" |
| 6 | `vs.analyzer/reader-symbol`, `vs.reader/reader-symbol`, `vs.reader-host/sym` | ground rows :96691, :96799-96800 → `$sym1` (:9870) / `$sym2` (:2017): the name's and the namespace's bytes copied into a new marker string |
| 6 | `reader-symbol-name`, `reader-symbol-ns`, `substring-from` | intern.vs:306, :312, :225 → `runtime_sym_name` / `runtime_sym_ns` / `runtime_subs` (runtime.vs:1764, :1785, :1731): "pure reads … + string_create leaf alloc", or nil |

Classes 4 and 6 are the ones `conj!` / `persistent!` and `str` / `name` already carry in `eo-core-class`; a rostered
leaf now runs the same code as a core fn of its class (`eo-class-call`; `eo-intrinsic-call` is removed). The builder
rows are qualified because the kernel binds them per namespace (a bare `make-list` is `vs.analyzer/make-list` in
analyzer.vs and `vs.reader/make-list` in reader.vs, and nothing in a user's namespace), so a bare call head no core
fn has is read first as an intern leaf and then through its own namespace's spelling (`eo-bare-class`). The roster
is the fallback: a spelling with a definition summarized in the compile's table is read from its summary first
(`eo-user-call`). No `.vs` file defines a rostered `vs.analyzer/`, `vs.reader/` or `vs.reader-host/` spelling
(`grep -n '^(defn-\? \(make-list\|make-vector\|reader-accum-new\|…\) ' src/vs/*.vs src/vs/*/*.vs`: no hit in
those namespaces). `form_runtime.vs:229-235` and `kernel_collections.vs:4018-4019` do define the `vs.form-runtime/`
and `vs.kernel-collections/` spellings, as one-line wrappers (`formNth` is `form-nth`, `formCount` is `form-count`,
`isList` is `list-form?`, `makeList` is `produceList`, `reader_accum_push` is `accumulator-push`); the rows for them
are declared from the ground rows and exports above, and which of the two a call on the pair reaches was not
checked here.

**The session check** (`session-roster43.txt` §1–§2; one fresh session, 6:35:45–6:44:02 PM ET, rc 0, 497 s; the
section exactly as in the tree, lines 7550–9524, 213 forms, plus §10's shims):

- effect rows 11 deftests / 136 assertions (14, 5, 6, 8, 6, 2, 38, 4, 36, 4, 13), ownership 6 / 30, the cell map's
  `the-modi-state-is-local` 9: **175 passed, 0 failed**. modi's four lines are §10's, unchanged.
- `the-intrinsic-roster`'s eight new assertions were written from the class rules before the run (commit
  `0426dcbbfeb` says so) and all eight held as written:

  | definition | lines |
  |---|---|
  | `(defn len [a] (js-length a))` | `effect 1 -` · `own 1 b -> scalar` |
  | `(defn at [a i] (js-nth a i))` | `effect 2 -` · `own 2 b,b -> alias:0.*` |
  | `(defn nm-of [s] (reader-symbol-name s))` | `effect 1 alloc` · `own 1 b -> fresh` |
  | `(defn mk [n] (vs.reader-host/sym n nil))` | `effect 1 alloc` · `own 1 b -> fresh` |
  | `(defn acc0 [] (vs.analyzer/reader-accum-new))` | `effect 0 alloc` · `own 0 - -> fresh` |
  | `(defn push [a x] (vs.analyzer/reader-accum-push a x))` | `effect 2 alloc` · `own 2 c,c -> reuse:0` |
  | `(defn seal [a] (vs.analyzer/make-list a))` | `effect 1 alloc` · `own 1 c -> reuse:0` |
  | `pair`: a new builder, pushed twice, sealed | `effect 2 alloc` · `own 2 c,c -> fresh` |

- **One E row, my probe's fault** (request 305): `eo-infer-source` over `(ns vs.analyzer) (defn … (make-list a))`
  threw `Unable to resolve symbol: make-list in this context`. `eo-infer-source` analyzes each form, and the analyzer
  does not resolve the bare leaf in a scope it is handed by name. So a bare row cannot be pinned through
  `eo-infer-source`; the deftest pins the qualified spellings, and the bare path is what the scans below run (they
  note each definition without analyzing it).

**The scans** (same session; the table emptied before each file; namespaces are the files' own, since a qualified
row holds for its spelling; "12" is §11's clean pass, "43" this run):

| file | definitions | arity entries | entries holding `any`, 12 → 43 | of them `any` alone with a shared result | entries projecting "pure" | calls read as an unknown callee | wall |
|---|---|---|---|---|---|---|---|
| `reader.vs` | 123 | 115 | 83 → 77 | 24 → 16 | 18 → 24 | 544 → 417 | 1.08 s |
| `macros.vs` | 633 | 633 | 607 → 435 | 276 → 23 | 25 → 197 | 848 → 175 | 12.0 s |
| `analyzer.vs` at `33b8180c6` | 1,599 | 1,519 | 1,311 → 1,019 | 395 → 78 | 181 → 444 | 10,586 → 4,460 | 41.0 s |
| `core.vs` | 2,840 | 2,837 | 2,730 → 2,730 | 1,024 → 1,024 | 106 → 106 | 13,902 → 13,902 | 21.6 s |
| `analyzer.vs`, this tree (the section in it) | 1,809 | 1,699 | 1,089 | 81 | 507 | 4,566 | 120.5 s |

From no roster at all (§11's "off"), analyzer.vs: unknown calls 18,260 → 4,460, entries holding `any` 1,435 → 1,019
of 1,519, entries projecting "pure" 78 → 444. The 13 names rostered here were 6,158 calls of §11's census, and the
unknown calls fell by 6,126 (more of a body is walked once fewer of its calls stop the reading).

**What is still unknown, analyzer.vs** (4,460 calls over 624 names): `accumulator-2` 518 · `accumulator-3` 418 ·
`accumulator-4` 244 · `accumulator-push` 217 · `accumulator-1` 212 · `vs-analyze` 144 · `wit-name` 139 · `nsc-name`
108 · `nsc-defs-has?` 79 · `__vs-jsConcat` 67 · `wit-kind` 60. Most of these are not leaves. `accumulator-1…7`,
`accumulator-push`, `accumulator-concat`, `wit-name` and `wit-kind` are analyzer.vs's own definitions at
:21255-21277 (this tree), below most of their call sites (446 of `accumulator-2`'s 547 sit above :21256, all 194
of `accumulator-push`'s above :21273), and `vs-analyze` (:18338) is called from above it too. The eight
accumulator names among the census's first thirty are 1,695 of the 4,460. Spec §2.1 reads a forward reference as
`any` whatever the records hold, so that a record's summary never depends on build history; under that rule these
stay `any` while the definitions sit below their callers. `nsc-*` are `vs.analyzer-scope`'s, a namespace the file
requires: read from records once step 5's transport exists.
reader.vs (417 over 91): the cursor leaves, `cursor-pos` 62 · `cursor-peek-byte` 55 · `cursor-advance-byte` 54 ·
`reader-error!` 41 · `cursor-slice` 22. macros.vs (175 over 77): its own `-f1-recur` 13, `shape-walk` 10 and below.
core.vs is unchanged: none of its `rt-*` / `num-*` / `prog-h-*` members is rostered.

**Where the session's time goes** (requests 332–338 of the first session and the second session,
`session-roster43.txt` §3–§4, 6:44:41–6:45:42 PM ET, rc 0, 61 s). §11 left open how much of the cost is the byte
compare, which in the session is §10's ASCII-table stand-in. Measured by redefining `eo-str<?` in the session to
answer false (a row's cells then stay in order of arrival; every count below is unchanged by it) and `eo-step!` to
count:

| file | walk steps | wall, compare as the stand-in | wall, compare off | compares |
|---|---|---|---|---|
| `analyzer.vs` at `33b8180c6` (1,599 definitions) | 118,348 | 41.6 s | 23.9 s | not counted |
| `analyzer.vs`, this tree (1,809 definitions) | 129,857 | 120.5 s | 27.1 s | 29,505 |

So the stand-in is 43% of the old file's wall and 77% of the edited file's. The section's own 210 definitions add
3.2 s with the compare off (27.1 − 23.9), 15 ms a definition, the same as the rest of the file; the 79.5 s they add
with it on is the stand-in ordering their `g:` cells (their slowest, `eo-user-call`, 2.3 s with 94 steps in its
last walk; with the compare off the slowest definition of the file is `ua-block`, 0.6 s, 842 steps). The 93 s
between the two walls went to at most 29,505 compares, 3.2 ms or more each, in the stand-in: the count was taken
with the compare answering false, where an insert passes every cell already there. The product's compare reads a
byte of each string through `cursor-peek-byte` where the stand-in scans a 95-entry table by `subs`. Compare off, the walk is 0.21 ms a step as session code (THE INLINER off). None
of these is a price: the section has not run as compiled code, and that measurement is the probe pair's.

**Tier 1** on this tree: `TIER1: GREEN` in the pre-commit hook of `0426dcbbfeb` (6:38 PM ET).

## 15. Two additions, checked the same way

2026-12-11, 6:50–7:00 PM ET. Tree: `ts/unit-3` at `71f273ba0` (source and test committed before the run, and its
message says so; it gives the run's start as 6:52 PM ET, which was 6:51:01).

- **A rostered qualified leaf passed as a fn value reads its row.** §14's write-up found that `eo-call-unk` read a
  bare leaf through `eo-core-call`, and so through the roster, but a qualified spelling with no summary only through
  `eo-var-verdict`. It now reads the roster first. Pin: `(defn counts [fs] (mapv vs.form-runtime/formCount fs))` →
  `effect 1 alloc` · `own 1 b -> fresh`.
- **The bare spelling has a deftest**, `a-bare-leaf-reads-its-namespaces-row`: a definition noted in a scope named
  `vs.analyzer` through `eo-note-top!` (no analysis, as `vs-def-core`'s call will note it) whose body is
  `(make-vector (reader-accum-push (reader-accum-push (reader-accum-new) x) y))` reads `effect 2 alloc` ·
  `own 2 c,c -> fresh`; the same bare `make-vector` noted in `u3.elsewhere` holds `any` with its parameter shared.
  The deftest puts `eo-table` back as it found it.

**The run** (`session-roster43.txt` §5–§6; one fresh session, 6:51:01–6:57:05 PM ET, rc 0, 364 s, no E row, no X
row; the section exactly as committed, lines 7550–9530, 213 forms, plus §10's shims): effect rows 12 deftests / 142
assertions (14, 5, 6, 8, 6, 2, 38, 4, 36, 4, 14, 5), ownership 6 / 30, the cell map's 9 — **181 passed, 0 failed**.
Both additions held as written. `TABLE-NIL true`: the table after the bare-leaf deftest is the one before it.

**The scans again, same session:** every count of §14's table is unchanged for `reader.vs`, `macros.vs`,
`analyzer.vs` at `33b8180c6` and `core.vs` (entries holding `any` 77 / 435 / 1,019 / 2,730; unknown calls 417 / 175
/ 4,460 / 13,902). So the fn-value reading moves no row of the compiler's own files; what it has is its pin. This
tree's analyzer.vs: 1,809 definitions, 1,089 entries holding `any`, 507 projecting "pure", 4,568 unknown calls (2
more than §14's: `eo-call-unk`'s new branch itself calls `accumulator-2`, a forward reference), 120.6 s with the
stand-in compare.

**Tier 1:** `TIER1: GREEN` in the pre-commit hook of `71f273ba0`.

**Held, unchanged:** `bin/vs build`. `git fetch origin main` at 6:49 PM ET: `origin/main` = `118cc688a50`;
`git merge-base --is-ancestor 4329607cdf1 origin/main` → rc 128 (`Not a valid object name`). No record is in any
commit of this branch.

# The harvest after the merge — red, the slab

## 16. `vs build` on the merged tree runs out of the session's slab, with or without this unit's section

2026-12-11, 8:00–8:55 PM ET. By the coordinator's order of ~8:05 PM ET, `claude/brave-babbage-fnyrq0` (73bbd6d735a:
main 118cc688a50 plus ef85e5f0046, 4329607cdf1, 73bbd6d735a, checked with `git log --oneline 118cc688a50..FETCH_HEAD`)
is merged into `ts/unit-3` as 56be4a53352; `sha256sum src/vs/kernel/wasm/valuescript.wasm` starts f4717ea8c7e38ecb.
The logs are in `harvest-oom.txt`. Every row was run on this box ("verified here") unless it says otherwise.

**The failing command.** `bin/vs build`, run alone, in the background, logged (8:12:54–8:20:29 PM ET, rc 1, 455 s):
`VS-BUILD FAILED (kernel rc 0 · corpus rc 1)`. The corpus harvest's log: `session ended during load 3 (rc=134)`; the
harvest session's stderr: `out of memory: no memory left in the slab, building a runtime block`, then a wasm
`unreachable` trap. Load 3 is `src/vs/analyzer.vs`, the only stale file (the plan before it, 8:01:27–8:12:40 PM ET,
rc 0: `VS-BUILD stale set: 210 records in 1 files` / `corpus src/vs/analyzer.vs 210`). The session stopped at its
form 2,984, `js-type-key`, line 21,909 of 25,831, with the slab at 32,689 pages, after every definition of the U3
section had compiled. No record was written: `git status --short` reads clean after the run.

**Where the memory went** (the session's own `P <id> <form> <before> <after analyze> <after ir> <after emit>` rows,
boot.vs:15482, summed over the 2,985 forms of the load): the slab grew from 3,281 to 32,689 pages. 704 of that grew
during analysis, 576 during IR, 5,344 during emit, and **22,784 between one form's emit and the next form's start**:
memory each form leaves behind. It grows evenly — a 16-page (1 MiB) step about every second form, no form above 32
pages, the 20 largest steps 480 pages together — so no single form is the cause. The U3 section's forms (session
forms 947–1329) cost 9.44 pages a form, the rest of the file 9.91.

**The reconcile** (the phantom-defect rule's TREE / TOOLS / FRESHNESS / RECONCILE):

| run | tree | pair | analyzer.vs | result |
|---|---|---|---|---|
| 4:42 PM ET (§12) | `ts/unit-3` before the merge | 53e611a8919c290b | with the section | every definition compiled; red only for the spanless records (the defect ef85e5f0046 fixes) |
| 8:12 PM ET | `ts/unit-3` at 56be4a53352 | f4717ea8c7e38ecb | with the section | out of the slab at form 2,984 (line 21,909 of 25,831, 85%), 32,689 pages; 22,784 kept between forms |
| 8:27 PM ET | a worktree at 73bbd6d735a, one comment added inside `ascii-lower` | f4717ea8c7e38ecb | main's, no section | out of the slab at form 2,979 (`mx-dl-fold`, line 22,562 of 23,851, 95%), 32,753 pages, rc 70 and no message; 22,960 kept between forms |
| 8:47 PM ET | a worktree at 118cc688a50, the identical input | 53e611a8919c290b | main's, no section | **lost**: the container restarted during the launcher's install preparation, before the harvest began; run again at 8:55 PM ET and stopped at 9:00 PM ET, as its harvest began, by the coordinator's order (the cause was found; below) |

TREE: 4329607cdf1 is an ancestor of the merge (`git merge-base --is-ancestor`, rc 0). TOOLS: the session image both
failing runs ran is `/root/.cache/vs-session/images/f4717ea8c7e38ecb…-45.0.1-83166ba31-x86_64.cwasm` (run 1's trap
names it); wasmtime 45.0.1, the pin. FRESHNESS: the reconcile ran in a new worktree with its own empty `.work`.
RECONCILE: main's own analyzer.vs, which this unit never touched, fails the same way on the same pair. So **any
edit of analyzer.vs fails to harvest on pair f4717ea8c7e38ecb**; the section only moves the failure earlier in the
file. On the previous pair the edited file (with the section) harvested every definition (§12), so the difference
lives in the pair change of 73bbd6d735a (ef85e5f0046's boot.vs, and the pair rebuilt with it) until proven otherwise.

**The cause — and a correction of this section as first committed (130738bdf).** That text said `ses_span_ins`
could account for "at most ~600 pages" and that the cause was not identified. The error ran low, by a factor of about
38: it counted the span tables' bytes, not what each one claims. The coordinator found the cause (2026-12-11 ~9:00 PM
ET), and it is that function: on pair f4717ea8c7e38ecb, ef85e5f0046's `ses_span_ins` copies the request's span table
into a fresh `ses_leaf` at every bare defn, and `ses_leaf` (boot.vs:14528-14542) serves a leaf of more than 10,240
bytes from a new coalescing page — `kernel/alloc_coalesc_page`, a 1 MiB, 16-page region — each time. analyzer.vs's
table is ~1,900 spans of 8 bytes, over that threshold, so every bare defn claims a region and the old one is
forgotten. Checked against this section's own rows: the memory kept between forms is exactly 1,424 such regions in
run 1 (22,784 pages) and 1,435 in run 2 (22,960); main's analyzer.vs has 1,519 bare defns
(`grep -c '^(defn \|^(defn- '`); and run 2's silent exit, rc 70, is `ses_leaf`'s own `(die 70)` when no page is
left. The previous pair harvested the whole file only because its cache was off after the file's first defn (the
defect ef85e5f0046 fixes: the replaced line set `nsp` to -1, so no span was ever inserted), and so it wrote spanless
records. The fix, by the coordinator: an in-place insert, the table allocated once a request — 9b5183930c2 (cited from
the coordinator's message; not on `claude/brave-babbage-fnyrq0`, still at 73bbd6d735a, when fetched here at 9:02 PM
ET). The coordinator builds its pair, proves it on a whole-file harvest of analyzer.vs and lands it; until then this
branch does not harvest analyzer.vs. `ses_put`'s entries (boot.vs:15168, the form's source span and a 20 + 8·deps byte
entry) stay as read: a few KB a form.

**The first launch after the merge** (the coordinator: "report how long it took"): in this checkout the first
command on the new pair, `bin/vs build --plan`, took 673 s against 57 s for the same command on the previous pair
(§12): about 616 s, by difference — the log names no step. In the reconcile worktree the launcher printed `this
tree pins a newer records release than the installed one; vs upgrade moves up` and prepared its install first
(`vs -e` evaluator 165 s, `vs` REPL start 735 s). `vs upgrade` was not run.

**Blocked, with the command:** `bin/vs build` on `ts/unit-3` at 56be4a53352 → `VS-BUILD FAILED (kernel rc 0 · corpus rc
1)`, harvest `session ended during load 3 (rc=134)`, `out of memory: no memory left in the slab`. It blocks the
section's 210 records and so any probe pair from this branch. The session is boot.vs's, inside the pair, so a fix
there ships in a pair, which is the coordinator's to land (9b5183930c2, above); this branch carries no record and
does not harvest analyzer.vs until the coordinator says that pair is landed. The merge 56be4a53352 stays.

## 17. core.vs's kernel rows: 24 more, what they move

The coordinator's 9:00 PM ET order holds the harvest of analyzer.vs until the `ses_span_ins` fix (9b5183930c2) is in
a landed pair, so this is source only, checked in the dev-image session like §14 and §15. Unit 1's probe pair is not
landed (origin/ts/unit-1 is `06cee238505`, its step 2, at 9:04 PM ET), so steps 4–11 wait; this is the open row §3
step 2 named ("core.vs's `rt-*` / `num-*` / `prog-h-*` members … each declared from its kernel port").

**Where the names come from.** core.vs declares its `rt-*` names (`(declare … rt-nil rt-nil?)`, core.vs:297) and
defines none of them: each is the kernel's `prog:vs.core/` export of that spelling (626 such exports in
program_runtime.vs). The 43-row scans read core.vs in a namespace named `on.core`, so a bare `rt-nil` there had no
`vs.core/` spelling to fall back on; this run scans it as `vs.core` before and after the new rows.

**What each row was declared from** (program_runtime.vs lines; a class is `eo-core-class`'s number):

| class | names | the kernel body read |
|---|---|---|
| 1 | `rt-nil` | :30036 (f1100): answers 0, nil |
| 1 | `rt-nil?`, `rt-map?`, `rt-truthy?`, `rt-str-byte?` | :29909, :29916, :30031 (`$ctruthy` :22776), :30157: `box_bool` of a read |
| 1 | `rt-strlen`, `rt-vcount`, `rt-kstat-at` | :29925, :30751, :30991: `cbox_i32` of a length, a count, an i32 load |
| 1 | `num-add`, `num-long` | `prog:vs.core/num-add/2` :4299 → `$n_arith` :3935 and `num-long/1` :4333 → `$n_icast` :4104: a number in every arm (an int, a long, a double, a big integer, a ratio, a decimal); core.vs's other arities (core.vs:5944-6031) fold the same row over their arguments |
| 2 | `rt-seqat`, `rt-hof-at` | :29971, :30172 → `$seqat` :27987: the item of a vector, a list, a builder, a tuple or a struct |
| 2 | `rt-struct-get` | :91466 → `$sst_at` :91468: the field, or a number boxed from it |
| 4 | `rt-accpush` | :29980 → `$accpush` :20770; it drops `$accpush`'s answer and answers the builder |
| 4 | `rt-vconj` | :29994 → `$vj!` :22759: `$vec_conj`, the metadata carried |
| 4 | `rt-passoc` | :30470 → `$passoc` :25407: `assoc` on a map (nil makes one; a refused cast is partiality, §2.1) |
| 6 | `rt-accnew`, `rt-map0`, `rt-vec0` | :29979 → `$accnew` :20759; :30415 → `$khm0` :21588; :30466 → `$vec_create` |
| 6 | `rt-scat`, `rt-ssub` | :33461 → `$scat` :9123; :33557 → `$ssub` :22382 (`$txt1_slice` marks the new leaf from the old, it holds nothing of it) |
| 17 | `rt-call1`, `rt-call2`, `rt-call3` | :30026-30029 → `$pcall<k>` :22784: a closure, an fn object, or a keyword / collection as a lookup, called with the others |

Class 17 is `apply`'s code in `eo-class-call`: the fn argument is read by `eo-fnarg!` with each argument or a part of
it (`eo-all-of`), which holds what `$pcall<k>` hands it. Not rows: `rt-var-find` (:31410, `vars/vr-find-str`: the var
table, a cell §2.1 has no name for), `num-equals` (:28153: its date arm calls the `" vs-jequiv"` hook through
`$jhook2`, a callee the walk cannot read), `prog-h-throwable` (core.vs:16422, a `defn` below its first use: `any` by
§2.1), and `aget`, `alength`, `i32`, `__vs-strConcat`, which have no `prog:` export.

The rows and their pins are in `c532949d3` (pushed before this check finished, at the Stop hook's order, its message
saying so); this section and `session-roster67.txt` are the check.

**The session check** (`session-roster67.txt`; one fresh session, 9:09:46–9:27:46 PM ET, rc 0, 1,080 s, of which
282.7 s compiled the merged tree's dev image's native module — the first session on this box since the merge
`56be4a53352`; the section exactly as in the tree, lines 7550–9551, 213 forms, plus §10's shims):

- effect rows 13 deftests / 153 assertions (14, 5, 6, 8, 6, 2, 38, 4, 36, 4, 22, 5, 3), ownership 6 / 30, the cell
  map's `the-modi-state-is-local` 9: **192 passed, 0 failed**, no E row. modi's four lines are §10's, unchanged.
- the eleven new assertions were written before the run and held as written:

  | definition | lines |
  |---|---|
  | `(defn nil0 [] (vs.core/rt-nil))` | `effect 0 -` · `own 0 - -> scalar` |
  | `(defn nilq [x] (vs.core/rt-nil? x))` | `effect 1 -` · `own 1 b -> scalar` |
  | `(defn sum2 [a b] (vs.core/num-add a b))` | `effect 2 -` · `own 2 b,b -> scalar` |
  | `(defn sat [v i] (vs.core/rt-seqat v 1 i))` | `effect 2 -` · `own 2 b,b -> alias:0.*` |
  | `(defn put [m k v] (vs.core/rt-passoc m k v))` | `effect 3 alloc` · `own 3 c,c,c -> reuse:0` |
  | `(defn cat2 [a b] (vs.core/rt-scat a b))` | `effect 2 alloc` · `own 2 b,b -> fresh` |
  | `(defn call1 [f a] (vs.core/rt-call1 f a))` | `:latent` `#{0}`, no `:any` |
  | `a-bare-core-leaf-reads-vs-cores-row` | a bare `rt-passoc` noted in `vs.core`: `effect 3 alloc` · `own 3 c,c,c -> reuse:0`; in `u3.elsewhere`, `:any` |

**What they move** (the scans of §14, same inputs; core.vs is read as `vs.core` before and after the rows, in one
session, the 43-row roster loaded for the first scan and the 67-row one for the second):

| file | unknown calls | distinct names | entries holding `any` | entries projecting "pure" |
|---|---|---|---|---|
| core.vs as `vs.core`, 43 → 67 rows | 13,894 → **7,284** | 1,028 → 1,004 | 2,730 → **2,622** of 2,837 | 106 → **203** |
| core.vs as `on.core` (§14's name), 67 rows | 13,902 (§14's figure) | 1,030 | 2,730 | 106 |
| macros.vs, §14's run → this one | 175 → 173 | 77 → 75 | 435 → 435 of 633 | 197 → 197 |
| analyzer.vs (33b8180c6) | 4,460 → 4,460 | 624 | 1,019 → 1,019 of 1,519 | 444 → 444 |
| reader.vs, §14's run → this one | 417 → 417 | 91 | 77 → 77 of 115 | 24 → 24 |

- **Against the expectation** (spec header, written before the run: "fall by up to 6,607"): core.vs fell by 6,610,
  three more than the bound — the bound ran **low**. It counted the 23 names that sat in the printed top 30; the
  24th, `rt-call3`, was not printed, and its calls are in the measured fall. All 24 names left the list (distinct
  1,028 → 1,004). The fall is not attributed further name by name: the session prints the top 30 only, `i32` reads
  94 after against 95 before, and the new readings walk what the unknown reading did not (a fn literal handed to
  `rt-call<k>` is now inlined, `eo-fnarg!`), so the fall is a net figure.
- In its own namespace core.vs reads 8 fewer unknown calls than as `on.core` with the same 43 rows (13,894 against
  13,902); the difference was not attributed.
- macros.vs names five new rows among the 30 `vs.core/rt-*` names it spells (`rt-hof-at`, `rt-map0` twice, `rt-scat`,
  `rt-strlen`); which two calls left its count was not printed (its top 14 names are §14's, unchanged), and its and
  reader.vs's before figures are §14's run, not a scan of this session.
- The "top" column of the scan (an entry that is `any` alone, no cell, a shared result) fell 1,012 → 607 in core.vs.

**Cost.** The scans took about twice §14's walls in this session (core.vs 46.9 s as `vs.core` against §14's 21.9 s
as `on.core`, 45.1 s as `on.core` here; analyzer.vs 85.9 s / 85.3 s against 40.8 s; macros.vs 24.4 s against 11.8 s)
on the merged tree's dev image. Whether the image or the box made the difference was not measured; §5's table stays
§14's run.

**Not done, and blocked.** Unchanged from §16: no record of the section is harvested (the coordinator's order until
the `ses_span_ins` fix is in a landed pair); steps 4–11 wait for unit 1's probe pair. Open rows of step 2: reader.vs's
cursor leaves (234 of its 417 unknown calls) need a reading this roster has no class for — a cursor's position read
and moved as a cell of its first argument, and `reader-error!`'s throw — and core.vs's next names (`num-mul`,
`rt-seqkind`, `rt-hof-len`, `rt-seqn`, `rt-accvec`, `rt-str?`, `rt-num`, …), each from its export when it is declared.

## 18. reader.vs's cursor leaves: 12 rows, five readings, what they move

Source only, as §17 (no harvest; steps 4–11 wait for unit 1's probe pair — origin/ts/unit-1 moved to its step 3,
`143853eb217`, at 9:29 PM ET, and has no pair). These are §3 step 2's other open rows: reader.vs's cursor leaves,
234 of its 417 unknown calls in §14's scan. A trial merge of `ts/unit-1` (143853eb217) into this branch is clean
(`git merge-tree --write-tree`: no conflicted file).

**Why a cursor is a cell.** `runtime_cursor_advance` (runtime.vs:705) and `runtime_cursor_advance_byte` (:770) store
the cursor's position (+16), line (+20) and column (+24) in place — "MUTATES pos/line/col IN PLACE (the
transient-exception write)" — and every peek reads the position. That is §2.1's "a `^:mutable` field's `set!`", so a
leaf that reads the position reads the cell its first argument is, and one that moves it writes that cell. No cursor
op stores the input (+28) after `runtime_make_reader` (:646) builds the cursor.

**What each row was declared from** (the ground row binds the `vs.reader/` spelling, program_runtime.vs:96611-96827;
the body is the op it names):

| class | names | the kernel body read |
|---|---|---|
| 16, a cell the frame made | `make-reader` | ground row :96802 → `$mkr2` :871 → `runtime_make_reader`: a new cursor holding its input |
| 23, the cell read, a scalar out | `cursor-pos`, `cursor-peek-byte`, `cursor-at-end?` | :96617 → `$cpos` :902 (the position, `cbox_i32`); :96616 / :96801 → `$cpb1` / `$cpb2` :885 (`runtime_cursor_peek_byte` :758, "Pure read"); :96613 → `$cae` :895 → `runtime_cursor_at_end_p` :675 |
| 24, the cell moved, a scalar out | `cursor-advance-byte` | :96612 → `$cab` :889 → `runtime_cursor_advance_byte` :770: the byte, or -1 at the end without a store |
| 25, the cell read, a new block out | `cursor-peek`, `cursor-loc` | :96615 → `$cpk` :893 → `runtime_cursor_peek` :689 (a new 1-char string, or a NIL block); :96614 → `$cloc` :899 (nil when no compile records locations, else `runtime_cursor_loc` :724's new `[line col]`) |
| 26, the cell moved, a new block out | `cursor-advance` | :96611 → `$cadv` :891 → `runtime_cursor_advance` :705: a new 1-char string |
| 27, an error built and thrown | `reader-error!`, `eof-error!`, `eof-error-after-hash!` | :96813, :96814, :96751 → `$rerr` :91089, `$reof` :91091, `$reofh` :91099 → `$rdr_throw` :91074: an ex-info of the message and a map of the reader's line and column (`passoc`), thrown (`pthrow_str`) |
| 6, a new block from reads | `cursor-slice` | :96827 → `$csl` :907: a new string leaf of the input's bytes [s, e) |

Not a row: `make-reader-all` (:96803 → `$mkra2`, which also empties the reader's symbol-meta table, `tbl_clear 456`:
a cell no name of §2.1 reaches).

The five readings (23–27) are `eo-class-call` arms that only these rows reach; `eo-core-class` has no name in them.
A move records the write alone, as `swap!` does (`eo-swap`). 27 answers nothing, as `throw` does, and keeps its
other arguments in the thrown value (`eo-args-escape`).

The rows and pins are in `a7e48e6d6` (pushed before this check finished, its message saying so); this section and
`session-roster79.txt` are the check.

**The session check** (`session-roster79.txt`; one fresh session, 9:33:13–9:40:23 PM ET, rc 0, 430 s, no native
compile; the section exactly as in the tree, lines 7550–9588, 213 forms, plus §10's shims):

- effect rows 13 deftests / 160 assertions (14, 5, 6, 8, 6, 2, 38, 4, 36, 4, 29, 5, 3), ownership 6 / 30, the cell
  map's `the-modi-state-is-local` 9: **199 passed, 0 failed**, no E row.
- the seven new assertions were written before the run and held as written:

  | definition | what is asserted |
  |---|---|
  | `(defn pos-of [r] (vs.reader/cursor-pos r))` | `effect 1 read-cell r:p0` · `own 1 b -> scalar` |
  | `(defn step [r] (vs.reader/cursor-advance-byte r))` | `effect 1 write-cell w:p0` · `own 1 b -> scalar` |
  | `(defn ch [r] (vs.reader/cursor-advance r))` | `effect 1 alloc,write-cell w:p0` · `own 1 b -> fresh` |
  | `(defn cut [r a b] (vs.reader/cursor-slice r a b))` | `effect 3 alloc` · `own 3 b,b,b -> fresh` |
  | `(defn bad [r m] (vs.reader/reader-error! r m))` | `effect 2 alloc,read-cell,throw r:p0`; params `[:borrowed :shared]` |
  | `(defn first-byte [s] (let [r (vs.reader/make-reader s nil)] (vs.reader/cursor-peek-byte r)))` | `effect 1 alloc` · `own 1 b -> scalar`: the reader the frame made is read and dropped there, so its read is masked (§2.1) and `s`, which only the reader holds, stays borrowed |

**What they move** (the same four inputs; reader.vs before and after in this session, the other three against
`session-roster67.txt`'s 67-row scans):

| file | unknown calls | distinct names | entries holding `any` | entries projecting "pure" |
|---|---|---|---|---|
| reader.vs, 67 → 79 rows | 417 → **160** | 91 → 79 | 77 → **57** of 115 | 24 → 24 |
| analyzer.vs (33b8180c6) | 4,460 → 4,438 | 624 → 621 | 1,019 → 1,006 of 1,519 | 444 → 446 |
| macros.vs | 173 → 172 | 75 → 74 | 435 → 435 of 633 | 197 → 197 |
| core.vs as `vs.core` | 7,284 → 7,284 | 1,004 | 2,622 of 2,837 | 203 |

- **Against the expectation** (spec header, written before the run: "fall by at least 247"): reader.vs fell by 257,
  inside the bound. All twelve names left the list (distinct 91 → 79): the ten the before list prints account for
  255 (`cursor-pos` 62, `cursor-peek-byte` 55, `cursor-advance-byte` 54, `reader-error!` 41, `cursor-slice` 22,
  `cursor-advance` 7, `cursor-at-end?` 6, `cursor-peek` 3, `eof-error!` 3, `make-reader` 2), and the other 2 are
  `cursor-loc`'s and `eof-error-after-hash!`'s, which it does not print.
- "pure" did not rise in reader.vs, as the header said it would not: the entries these calls made `any` now read a
  cell or throw, so they project "impure". The scan's "top" column (`any` alone, no cell, a shared result) fell
  16 → 4.
- analyzer.vs and macros.vs move by their own qualified `vs.reader/` calls; which ones was not printed (their top
  names are unchanged).

**Not done, and blocked.** As §17. reader.vs's 160 left are names this unit has not read (`reader-keyword` 12,
`rt-char-of-code` 9, `skip-sentinel?` 8, `reader-array?` 8, …) and `make-reader-all` (not a row); core.vs's next
names are §17's.

## 19. A second batch of core.vs's kernel rows: 17 more, what they move

Source only, as §17 and §18. The top of core.vs's remaining unknown list (§17's after list, core.vs read as
`vs.core`), each from the body of its `prog:vs.core/` export (program_runtime.vs):

| class | names | the kernel body read |
|---|---|---|
| 1 | `num-sub`, `num-mul` | `num-sub/2` :4300, `num-mul/2` :4301 → `$n_arith` :3935 (as `num-add`, §17); core.vs's other arities fold the same rows |
| 1 | `num-lt` | `num-lt/2` :4656 → `$pcmpf` :24651: `box_bool` of a comparison; core.vs's other arities chain it (`num-chain`) |
| 1 | `num-band` | `num-band/2` :4698 → `$n_bitop` :4682: `mk_lng` of the bits |
| 1 | `rt-floor-div`, `rt-num` | :29888 (`cpnum` of a floor); :29868 (the number itself, or one made from it: a number in every arm) |
| 1 | `rt-num?`, `rt-str?`, `rt-text?`, `rt-lazy?` | :30136, :29911, :23638, :29912: `box_bool` of a test |
| 1 | `rt-seqkind`, `rt-seqn`, `rt-hof-len` | :29968, :29969, :30167: `cbox_i32` of a kind, a count |
| 1 | `rt-str-find` | :33579 → `$rt_str_find` :33575: the index boxed, or nil |
| 3 | `rt-accvec` | :29984 → `$accvec` :23786: a new kernel vector of the builder's items, which therefore holds them |
| 6 | `rt-mksym2` | :33570 → `$mksym2` :22401: a marker string from the two names |
| 17 | `rt-call0` | :30025 → `$pcall0` :22780: the fn called with nothing |

Not rows, by the rule `num-equals` set in §17 (a body that can run program code is not a row): `rt-str1` (:33460 →
`$pstr1` :29641, whose last arm, `$cv_prstr` :25498, calls the program's `pr-str` closure; it also answers a string
argument itself), `rt-write` (:34032 → `$vsprintx`, the same `$cv_prstr` for anything not a string), `rt-items`
(:29966 → `$pitems` :23682: its argument itself, a lazy seq realized, or the `" vs-jseq"` hook); and `rt-var-set!`
(:31404, the var table, as `rt-var-find`).

The rows and pins are in `89448bf90` (pushed before this check finished, its message saying so); this section and
`session-roster96.txt` are the check.

**The session check** (`session-roster96.txt`; one fresh session, 9:44:12–9:52:28 PM ET, rc 0, 496 s, no native
compile; the section exactly as in the tree, lines 7550–9602, 213 forms, plus §10's shims):

- effect rows 13 deftests / 164 assertions (the roster's 33), ownership 6 / 30, the cell map's
  `the-modi-state-is-local` 9: **203 passed, 0 failed**, no E row.
- the four new assertions were written before the run and held as written: `(vs.core/num-lt a b)` is
  `effect 2 -` · `own 2 b,b -> scalar`; `(vs.core/rt-accvec b)` is `effect 1 alloc` · `own 1 c -> fresh` (the
  builder is held by the new vector, as `wrap`'s `x` is by its map); `(vs.core/rt-mksym2 n m)` is `effect 2 alloc`
  · `own 2 b,b -> fresh`; `(vs.core/rt-call0 f)`'s `:latent` is `#{0}`.

**What they move:**

| file | unknown calls | distinct names | entries holding `any` | entries projecting "pure" |
|---|---|---|---|---|
| core.vs as `vs.core`, 79 → 96 rows | 7,284 → **6,228** | 1,004 → 987 | 2,622 → **2,554** of 2,837 | 203 → **267** |
| reader.vs, macros.vs, analyzer.vs (§18's) | 160, 172, 4,438: unchanged | | | |

- **Against the expectation** (spec header, written before the run: "about 1,052"): core.vs fell by 1,056. All 17
  names left the list (distinct 1,004 → 987) and account for 1,052; the other 4 are a net figure — `rt-items`, not a
  row, reads 51 against 52, and the rest is not printed.
- The scan's "top" column fell 607 → 574.

**Where core.vs stands.** Of the 6,228 left, the printed top is: `prog-h-throwable` 202 (a forward reference, §17),
`__vs-strConcat` 133, `aget` 115, `i32` 94, `alength` 77, `kr.runtime_deref` 61 (host and emitter spellings with no
`prog:` export), `num-equals` 131, `rt-str1` 59, `rt-items` 51, `rt-write` 51 (bodies that run program code),
`rt-var-find` 120, `rt-var-set!` 75 (the var table), `frame-slot-offset` 75 and the next names (`rt-sym?` 46,
`type-byte` 44, `rt-set?` 43, `num-ge` 43, …), each 46 or fewer. Every name above 46 calls is now a row or is
named here with the reason it is not one, except `frame-slot-offset`, whose binding was not read (no `prog:`
export, no intern.vs row by that spelling). A further batch moves at most 46 calls a row.

## 20. A third batch of core.vs's kernel rows: 9 more, what they move

Source only, as §17 to §19. The next names of §19's after list (core.vs read as `vs.core`), each from the body its
spelling is bound to (program_runtime.vs):

| class | names | the kernel body read |
|---|---|---|
| 1 | `rt-sym?`, `rt-set?`, `rt-kw?` | `prog:vs.core/rt-sym?` :30126, `rt-set?` :29920, `rt-kw?` :30047: `box_bool` of a test |
| 1 | `num-ge` | `num-ge/2` :4659 → `$pcmpf` :24651, as `num-lt` (§19) |
| 1 | `rt-char-of-code` | :30066 → `$ch_of_cp`: a char, read as `char` is; a cast refused is partiality, not `:throw` (§2.1) |
| 3 | `rt-seq-from` | :29973 → `$seq_from` :27215: the seq itself from 0, else a view of it, else a builder view of its items; read as `seq` and `drop` are (`eo-core-class` 3) |
| 6 | `__vs-strConcat` | no `prog:` export: the ground row `["u.f2" "vs.core/__vs-strConcat" "scat"]` (:96809) binds it to `$scat` :9123, `rt-scat`'s body (§17): a new string of the two texts (`$coerce_str`, :9082, traps on a class it cannot render: partiality) |
| 6 | `rt-list0` | :29989 → `$pg_list_create`: a new empty list |
| 16 | `rt-atom-new` | :31454 → `$katom` :21177: a new atom holding its argument, as `atom` |

**A correction to §19.** §19's last paragraph, and the spec's "Not rows" until this batch, called `__vs-strConcat`
a host or emitter spelling with no `prog:` export. It has no export, but the ground row above binds it, so it is a
row. The discriminator is the ground rows (`grep -n '"vs.core/__vs-strConcat"' program_runtime.vs`), which §19 did
not search.

Left out: `rt-struct-set-mut` (:91529 → `$sst_put`: a field of its first argument written in place, the struct
answered) and `rt-acc-set` (:30224: a builder slot written in place). Each writes into its first argument and
stores a value there. Class 4 reads an update that answers a new or reused block, and no class reads a field
written in place, so both stay unknown until one does.

The rows and pins are in `e494f949c` (pushed before this check, its message saying so); this section and
`session-roster105.txt` are the check.

**The session check** (`session-roster105.txt`; one fresh session, 10:02:09–10:10:18 PM ET, rc 0, 489 s, no native
compile; the section exactly as in the tree, lines 7550–9608, 213 forms, plus §10's shims):

- effect rows 13 deftests / 167 assertions (the roster's 36), ownership 6 / 30, the cell map's
  `the-modi-state-is-local` 9: **206 passed, 0 failed**, no E row.
- the three new assertions were written before the run and held as written: `(vs.core/__vs-strConcat a b)` is
  `effect 2 alloc` · `own 2 b,b -> fresh`; `(vs.core/rt-seq-from c 1 i)` is `effect 2 alloc` · `own 2 c,c ->
  fresh`; `(vs.core/rt-atom-new v)` is `effect 1 alloc` · `own 1 c -> fresh`.

**What they move:**

| file | unknown calls | distinct names | entries holding `any` | entries projecting "pure" |
|---|---|---|---|---|
| core.vs as `vs.core`, 96 → 105 rows | 6,228 → **5,806** | 987 → 978 | 2,554 → **2,537** of 2,837 | 267 → **284** |
| reader.vs | 160 → **151** | 79 → 78 | 57 → **54** of 115 | 24 → 24 |
| macros.vs, analyzer.vs (§19's) | 172, 4,438: unchanged | 74, 621 | 435, 1,006 | 197, 446 |

- **Against the expectation, core.vs fell by less than expected** (spec header, written before the run: "about
  5,768", a fall of about 460). It fell by 422, so 38 more remain than expected. All 9 names left the list (distinct
  987 → 978) and account for the 460. The other names rose by a net 38: in the printed list, `aget` 115 → 123,
  `alength` 77 → 84 and `frame-slot-offset` 75 → 77 (17); the other 21 are below the cut.
- Why they rose: this was read from the source, not isolated by a run. The scan counts readings, not call sites
  (`eo5.vs`'s `eo-unknown-call` notes a name each time a call is walked). A loop body is walked once per turn of its
  fixed point, up to five turns (`eo-loop`, analyzer.vs:8928, its five turns at :8948–8951). A loop variable that was `any` before (an unknown
  call's value) covers at once. Now it holds a known value, it can take more turns, and the unknown calls in that
  body (`aget` and `alength` read arrays in loops) are counted once a turn. Isolating it would need a count by call
  site. That would be a new instrument, and none was built.
- reader.vs fell by exactly its 9 `vs.core/rt-char-of-code` calls, as expected. macros.vs and analyzer.vs did not
  move.
- The scan's "top" column fell 574 → 552.

**Where core.vs stands.** Of the 5,806 left, the printed top 30 holds:

- `prog-h-throwable` 202, a forward reference (§17);
- the host and emitter spellings with no binding read: `aget` 123, `i32` 94, `alength` 84, `kr.runtime_deref` 61,
  `type-byte` 44, `i64` 44, `line-view?` 39, `frame-slot-offset` 77 and the other `frame-*` slot leaves;
- the bodies that run program code: `num-equals` 131, `rt-str1` 59, `rt-items` 51, `rt-write` 51;
- the var table: `rt-var-find` 120, `rt-var-set!` 75;
- the two in-place writes left out above: `rt-acc-set` 42, `rt-struct-set-mut` 39;
- below those, names of 41 calls or fewer (`prog-h-class-name` 41, `rt-cell-rest` 37, `rt-atom-peek` 36, …).

## 21. A fourth batch of core.vs's kernel rows: 7 more, what they move

Source only, as §17 to §20. The next names of §20's after list (core.vs read as `vs.core`), each from the body its
spelling is bound to (program_runtime.vs). The spec's 10:21 PM ET amendment held the expected delta before the source
edit.

| class | names | the kernel body read |
|---|---|---|
| 1 | `rt-var?` | :91370 → `box_bool` of `$varp` :26785 (a word test of the block) |
| 1 | `num-addp` | `num-addp/2` :4303 → `$n_arith`, as `num-add` (§17) |
| 2 | `rt-cell-first`, `rt-cell-rest` | :29959, :29960: a CONS cell's two slots, `i32.load` at +24 / +28 |
| 3 | `rt-lix` | :29967 → `$lix` :23741: its argument itself when it is not a kernel list, else a new builder holding the list's items by reference; read as `rt-seq-from` (§20) |
| 6 | `js-typeof` | no `prog:` export: the ground row `["u.f1" "vs.core/js-typeof" "jstype"]` (:96642) binds `$jstype` :9164, which answers a new string in every arm (`$lit6` :5235 allocates; "function" by `$mklit`); a negative handle traps (partiality) |
| 12 | `rt-atom-peek` | :31475: `$katom_ref`, then the atom's current value handed out under a read epoch (`retire_begin_read` / `tally_handout_strict` / `retire_end_read`, retried until the hand-out holds); read as `deref` |

Not rows: `rt-epoch-unpin` (:31364, `rk_ep_unpin`: leaves the thread's pin and ends its read epoch, a cell this
vocabulary has no name for); `prog-h-class-name`, `prog-h-iface-method`, `prog-h-tuple?` are core.vs `defn`s (:16574,
:15300, :18052) with 34, 28 and 26 of their text calls above the definition (forward references, `any` by §2.1).

The rows and pins are in `131978e9f` (pushed before this check, its message saying so); this section and
`session-roster112.txt` are the check.

**The session check** (`session-roster112.txt`; one fresh session, 10:22:10–10:30:43 PM ET, rc 0, 513 s, no native
compile; the section exactly as in the tree, lines 7550–9616, 213 forms, plus §10's shims):

- effect rows 13 deftests / 172 assertions (the roster's 41), ownership 6 / 30, the cell map's
  `the-modi-state-is-local` 9: **211 passed, 0 failed**, no E row.
- the five new assertions were written before the run and held as written: `(vs.core/num-addp a b)` is `effect 2 -`
  · `own 2 b,b -> scalar`; `(vs.core/rt-cell-rest c)` is `effect 1 -` · `own 1 b -> alias:0.*`; `(vs.core/rt-lix
  it)` is `effect 1 alloc` · `own 1 c -> fresh`; `(vs.core/js-typeof x)` is `effect 1 alloc` · `own 1 b -> fresh`;
  `(vs.core/rt-atom-peek a)` is `effect 1 read-cell r:p0` · `own 1 b -> alias:0.@`.

**What they move:**

| file | unknown calls | distinct names | entries holding `any` | entries projecting "pure" |
|---|---|---|---|---|
| core.vs as `vs.core`, 105 → 112 rows | 5,806 → **5,575** | 978 → 971 | 2,537 → **2,530** of 2,837 | 284 → **291** |
| reader.vs, macros.vs, analyzer.vs (§20's) | 151, 172, 4,438: unchanged | 78, 74, 621 | 54, 435, 1,006 | 24, 197, 446 |

- **Against the expectation** ("about 5,566 to 5,600", a fall of 208 to 240 less what other names rise): core.vs fell
  by 231, inside the band. All 7 names left the list (distinct 978 → 971). The six printed ones account for 208. The
  other 23 are `rt-cell-first`'s calls, net of the rises. `rt-cell-first` is below §20's printed cut (at most 32), and
  the only printed rise is `frame-slot-offset` 77 → 78.
- The scan's "top" column fell 552 → 530.

**Where core.vs stands.** The printed top 30 of the 5,575 left is the names §20 lists, which are excluded with their
reasons or left out. Below those come names of 32 calls or fewer: `flat-map?` 32, `rt-atom-meta-get` 32, `rt-ident?` 31,
`num-subp` 31, `num-mulp` 31, `num-shr` 31, ….

## 22. A fifth batch of core.vs's kernel rows: 35 more, what they move

Source only, as §17 to §21. All but four of these names were below §21's printed cut. They were chosen by ranking
every `prog:vs.core/` export and ground-row spelling not yet a row by its core.vs text calls, then reading each body
(program_runtime.vs). The spec's 10:33 PM ET amendment held the expected delta before the source edit.

| class | names | the kernel body read |
|---|---|---|
| 1 | `num-subp`, `num-mulp` | `num-subp/2` :4304, `num-mulp/2` :4305 → `$n_arith`, as `num-add` (§17) |
| 1 | `num-min`, `num-max` | :4326, :4325 → `$n_maxmin` :4047: one of the two numbers |
| 1 | `num-div` | :4302 → `$n_div`: a number; by zero `$nr_div0` refuses it, which is partiality, as integer `/` by zero is (§2.1) |
| 1 | `num-shr` | :4703 → `$n_bitop`, as `num-band` (§19) |
| 1 | `rt-sorted?`, `rt-ident?`, `rt-thrown?`, `rt-raw?`, `rt-char?`, `rt-rec-struct?`, `rt-klist?`, `rt-vec?`, `rt-strlen-gt?`, `rt-nan?`, `rt-transient?`, `rt-fn?`, `rt-cell?`, `rt-kvec?`, `rt-kroot?`, `rt-bigint?`, `rt-acc?` | :23657, :30059, :33417, :29910, :30065, :27601, :30127, :30481, :33562, :30154, :30539, :30045, :29913, :30128, :29915, :30145, :30130: `box_bool` of a test |
| 1 | `rt-count`, `rt-nkind`, `rt-typed-kind`, `rt-arr-kind`, `rt-str-byte-at`, `rt-text-count` | :29955 (kernel `cnt`), :3568, :91412, :91418, :10923, :25977: `cbox_i32` of a count, a kind or a byte |
| 1 | `rt-trunc`, `rt-idx` | :29880, :29903: the number itself, or one made from it |
| 1 | `rt-char-code` | :29928: the code point boxed; a string that is not one character is refused (`pthrow_cls` of a ClassCastException), a cast refused, which is partiality |
| 3 | `rt-acclist` | :29983 → `$plist_acc`: a new list of the builder's items, each by reference; read as `rt-accvec` (§19) |
| 6 | `rt-ssub-r` | :33566 → `$ssub`, as `rt-ssub` (§17) |
| 6 | `rt-jstype` | :30040 → `$jstype`, as `js-typeof` (§21) |

Not a row: `rt-atom-meta-get` (:31513 → `ameta_get` of the atom's ref): it reads the atom's metadata map. That is a
part of the atom that no class reads; class 12's `@` is the atom's value.

The rows and pins are in `2abe5bb2e` (pushed before this check, its message saying so); this section and
`session-roster147.txt` are the check.

**A new instrument (scratch, not in the tree).** `eo6.vs`'s `eo-unk-count` prints each named callee's count among
the scan's unknown calls, and their sum. That gives the batch's names exact before and after counts below the cut. Its
text, as sent:

```
(defn eo-unk-count [nms]   ;; scratch: each name's count in eo-unk, and their sum
  (let [v (deref eo-unk)
        n (count v)]
    (loop [k 0 sum 0 out ""]
      (if (< k (count nms))
        (let [nm (nth nms k)
              c (loop [i 0 c 0] (if (< i n) (recur (+ i 1) (if (= (nth v i) nm) (+ c 1) c)) c))]
          (recur (+ k 1) (+ sum c) (str out " " nm "×" c)))
        (str "CNT sum=" sum out)))))
```

**The session check** (`session-roster147.txt`; one fresh session, 10:34:26–10:43:33 PM ET, rc 0, 547 s, no native
compile; the section exactly as in the tree, lines 7550–9633, 213 forms, plus §10's shims and `eo6.vs`):

- effect rows 13 deftests / 176 assertions (the roster's 45), ownership 6 / 30, the cell map's
  `the-modi-state-is-local` 9: **215 passed, 0 failed**, no E row.
- the four new assertions were written before the run and held as written: `(vs.core/num-div a b)` is `effect 2 -`
  · `own 2 b,b -> scalar`; `(vs.core/rt-ident? a b)` is the same; `(vs.core/rt-acclist b)` is `effect 1 alloc` ·
  `own 1 c -> fresh`; `(vs.core/rt-ssub-r s a j)` is `effect 3 alloc` · `own 3 b,b,b -> fresh`.

**What they move:**

| file | unknown calls | distinct names | entries holding `any` | entries projecting "pure" |
|---|---|---|---|---|
| core.vs as `vs.core`, 112 → 147 rows | 5,575 → **4,753** | 971 → 936 | 2,530 → **2,436** of 2,837 | 291 → **385** |
| analyzer.vs | 4,438 → **4,429** | 621 → 619 | 1,006 → 1,006 | 446 → 446 |
| macros.vs | 172 → **170** | 74 → 72 | 435 → 435 | 197 → 197 |
| reader.vs | 151: unchanged | 78 | 54 | 24 |

- **The 35 names, counted exactly** (`eo-unk-count`, before → after): 820 calls → 0, every name to 0. The groups were
  346 (`num-subp` 31, `num-mulp` 31, `num-min` 30, `num-max` 28, `num-div` 30, `num-shr` 31, `rt-sorted?` 30,
  `rt-ident?` 31, `rt-thrown?` 25, `rt-count` 27, `rt-raw?` 25, `rt-char?` 27), 274 (`rt-trunc` 23,
  `rt-rec-struct?` 29, `rt-klist?` 28, `rt-char-code` 24, `rt-vec?` 21, `rt-nkind` 21, `rt-idx` 21,
  `rt-typed-kind` 21, `rt-strlen-gt?` 30, `rt-nan?` 18, `rt-transient?` 20, `rt-str-byte-at` 18) and 200 (`rt-fn?`
  18, `rt-cell?` 23, `rt-kvec?` 17, `rt-kroot?` 18, `rt-bigint?` 13, `rt-arr-kind` 12, `rt-text-count` 13, `rt-acc?`
  12, `rt-acclist` 27, `rt-ssub-r` 30, `rt-jstype` 17). `rt-atom-meta-get`, not a row, read 32 before and after.
- **Against the expectation** (about 4,742, band 4,490 to 4,827): core.vs fell by 822, inside the band. That is 11
  less than the point estimate, so the estimate ran high by 11. Its basis, text calls × 1.156, put the 35 names at
  833; they counted 820. The other 2 of the fall are a net elsewhere (`num-equals` 131 → 130 in the printed list). No
  printed name rose this time.
- analyzer.vs fell by its 9 qualified calls (`vs.core/rt-char?` 6, `vs.core/rt-nkind` 2, `vs.core/rt-text-count`
  1), as expected. macros.vs fell by 2 against an expected 3. One of its three text calls (`vs.core/rt-kvec?`,
  `rt-char?`, `rt-str-byte-at`, one each) was not read as an unknown call before. Which one was not measured; this
  run counted only core.vs's scan by name.
- The scan's "top" column fell 530 → 470.

**Where core.vs stands.** Of the 4,753 left, the printed top 30 is §20's list with its reasons. Below it come
`flat-map?` 32 and `prog-h-reduced?` 26, core.vs `defn`s (:18809, :7538); `prog-h-cast-error` 27 (:16563);
`rt-atom-meta-get` 32 (above); `cons-cell` 28 and `vs-pr-str` 26, whose bindings were not read. Everything past the
printed list is 32 calls a name or fewer.

## 23. A sixth batch: the in-place slot write (classes 28 and 29) and the struct allocators

Source only, as §17 to §22. The spec's 10:47 PM ET amendment held the expected delta before the source edit.

| class | names | the kernel body read |
|---|---|---|
| 28 | `rt-struct-set-mut` | :91529 → `$sst_put`: field i of s written in place by its type code (an int32, a float64, a boolean, a ref slot after the tally's hold), s answered; an index past the shape traps (partiality) |
| 29 | `rt-acc-set` | :30224: a builder's slot i set to x in place, x answered ("a transducer run's per-stage state, a builder no other value holds"); an index past the length is refused with an ArrayIndexOutOfBounds (partiality, as `nth` out of range, §2.1) |
| 6 | `rt-struct-alloc`, `rt-struct-alloc-t` | :91460 → `kernel/struct_alloc`, :91813 → the same with the type's word @+4 and the layout @+8: a new struct, its header only (rule 12: the builder writes every field) |
| 1 | `rt-struct-shape` | :91462: `cbox_i32` of the shape |

**The reading.** §2.2 says a borrowed argument may have "cells reached from it" written, and that a value written into
a cell is shared even when the cell is reached from a borrowed parameter. A slot written in place on an argument the
callee does not return is such a cell. So classes 28 and 29 share one arm (analyzer.vs, before class 18). It writes a
cell of argument 1 (`eo-cell!` "w") and stores argument 3 in it, as class 13 (`reset!`) stores (`eo-store!`): the
value is held by the block when the frame built the block (`eo-frame-cell?`, "a cell (or any block) the frame
built, whole"), and is shared otherwise. Class 28 answers argument 1, class 29 the stored value. `eo-cell!` on a
block the frame built only flags it as written (analyzer.vs:7946-7948), and `eo-settle!` makes the write an effect
only when the block escapes. So a generated constructor reads as F1's gate reads it (analyzer.vs:7131-7137): an
allocation, its writes masked, its fields consumed into a fresh result.

The rows and pins are in `468a083df`. `3a4479221` renamed the constructor pin's leaf from `mk` to `ctor` before any
run: leaf-sums already defines `mk` (the symbol builder, pinned above it). This section and `session-roster152.txt`
are the check.

**The session check** (`session-roster152.txt`; one fresh session, 10:49:22–10:57:48 PM ET, rc 0, 506 s, no native
compile; the section exactly as in the tree, lines 7550–9652, 213 forms, plus §10's shims and `eo6.vs`):

- effect rows 13 deftests / 179 assertions (the roster's 48), ownership 6 / 30, the cell map's
  `the-modi-state-is-local` 9: **218 passed, 0 failed**, no E row.
- The three new assertions were written before the run and held as written:
  - `(vs.core/rt-struct-set-mut s i v)` is `effect 3 write-cell w:p0` · `own 3 c,b,s -> alias:0`: the write goes
    through the first parameter, the struct is answered (consumed), and the stored value is shared;
  - `(vs.core/rt-acc-set b i x)` is `effect 3 write-cell w:p0` · `own 3 b,b,s -> alias:2`;
  - the constructor `(let [s (vs.core/rt-struct-alloc-t 7 0 0 0)] (vs.core/rt-struct-set-mut s 0 a)
    (vs.core/rt-struct-set-mut s 1 b) s)` is `effect 2 alloc` · `own 2 c,c -> fresh`.

**What they move:**

| file | unknown calls | distinct names | entries holding `any` | entries projecting "pure" |
|---|---|---|---|---|
| core.vs as `vs.core`, 147 → 152 rows | 4,753 → **4,666** | 936 → 933 | 2,436 → **2,431** of 2,837 | 385 → **386** |
| reader.vs, macros.vs, analyzer.vs (§22's) | 151, 170, 4,429: unchanged | 78, 72, 619 | 54, 435, 1,006 | 24, 197, 446 |

- **The names, counted exactly** (`eo-unk-count`, before → after): `rt-struct-set-mut` 39 → 0, `rt-acc-set` 42 → 0,
  `rt-struct-shape` 6 → 0, `rt-struct-alloc-t` 0 → 0, `rt-struct-alloc` 0 → 0 (`rt-atom-meta-get`, not a row, 32 →
  32). The fall of 87 is exactly 81 + 6; no other name moved.
- **Against the expectation, core.vs fell by less than expected** (about 96, "at least 94"): it fell by 87, below
  the stated floor. The expectation was high by 9, and its floor rested on a wrong premise: that each text call of
  `rt-struct-alloc-t` (7) was read as an unknown call. None was. The cause was read from the source, not isolated by
  a run. The scan driver (`eo4b.vs`'s `eo-scan-def-name`, scratch) registers one name per top-level form, and for a
  `declare` that is its first symbol. core.vs:353 is `(declare rt-struct-alloc-t rt-struct-set-mut …)`, so
  `rt-struct-alloc-t` was a name of `vs.core` in the scan. Its calls resolved as `vs.core/rt-struct-alloc-t`
  (`f1-qname`) through `eo-user-call` to `eo-var-verdict` (analyzer.vs:8613), which F1's roster answers "pure": a
  block of unknown kind holding the arguments, not an unknown call. `rt-struct-set-mut`, the declare's second
  symbol, was not registered, took the bare path, and counted 39. This is a property of the scratch driver, not of
  the product: a compile defines every declared name. The row changes `rt-struct-alloc-t`'s reading from that
  unknown-kind block to class 6's fresh block, which the unknown count does not see.
- The scan's "top" column fell 470 → 466.

**Where core.vs stands.** Of the 4,666 left, the printed top 30 is §20's list less the two writes, with their
reasons. Every name past the printed list has 32 calls or fewer.

## 24. u5's report: a destructured name is a part (re-derived, then fixed)

The report (u5 in/u5.md 10:46 PM ET, routed by C at 11:05 PM ET; read in the source, not run): `eo-bind` bound every
name of a vector or map pattern to `(eo-join v (eo-ext v "?"))`, the whole value joined with a part, because
`add-binding-locals` answers names, not which name is the `:as`. So returning `x` in `(fn [[k x]] x)` reached
`eo-fate!`'s whole branch, and `param-use` answered `:escapes` where U5 §2.1 needs `:borrowed-read`. The spec's 11:05 PM
and 11:15 PM ET amendments held each run's expected result before it.

**Re-derived first** (`session-eobind.txt` §2, run 1, 11:05:59–11:13:02 PM ET, rc 0, 425 s): with `eo-bind` as
committed at `6135cde32` loaded over the section, all five shapes answer `:escapes`: `(fn [[k x]] x)`,
`(fn [{:keys [a]}] a)`, `(fn [[k x :as all]] all)`, `(fn [{:keys [a] :as m}] m)`, `(fn [[k & r]] r)`. The report
holds for the first two; the last three are right to escape.

**The fix** (`a6bd5c1aa`, `a09dbefdc`; §2.6 "A destructured name is a part"): a destructured name binds the part
`(eo-ext v "?")`; the pattern's own `:as` name (`eo-pat-as`) binds the value itself; a vector pattern's `& name`
(`eo-pat-rest`) binds the value joined with its part, as `nthnext`'s view (class 3) holds what it views. Ownership
still reads only the tally's holds: a part returned is a read of the argument, the argument itself returned is held by
the result.

**Run 1 found the fix's own defect:** it answered `(fn [[k x]] x)` `:borrowed-read` and `(fn [[k & r]] r)`
`:escapes`, and threw on the other three: `name: not a string, symbol or keyword: #object[]` (three E rows).
`eo-pat-as` called `name` on a reader keyword, which the session refuses; the section reads a reader keyword's name
with `.-name` (`eo-key-step`, analyzer.vs:8071). Fixed in `62c9633ae`. The four scans of run 1 went through the
throwing `eo-pat-as` and raised nothing, so none of the four files reaches a keyword inside a destructuring pattern
that the scan walks.

**The check** (`session-eobind.txt` §4, run 2, 11:16:23–11:23:25 PM ET, rc 0, 422 s; tree `7fb134543`, the section
analyzer.vs:7550-9688 with no old `eo-bind`):

| shape | HEAD before (`6135cde32`) | the fix (`62c9633ae`) |
|---|---|---|
| `(fn [[k x]] x)` | `:escapes` | **`:borrowed-read`** |
| `(fn [{:keys [a]}] a)` | `:escapes` | **`:borrowed-read`** |
| `(fn [[k x :as all]] all)` | `:escapes` | `:escapes` |
| `(fn [{:keys [a] :as m}] m)` | `:escapes` | `:escapes` |
| `(fn [[k & r]] r)` | `:escapes` | `:escapes` |

- The five are pinned in `u3_ownership_test.vs`'s `own-of-and-param-use` (`a6bd5c1aa`), C's line first.
- effect rows 13 deftests / 179 assertions, ownership 6 / 35 (`own-of-and-param-use` 5 → 10), the cell map's 9:
  **223 passed, 0 failed**, no E row, as expected.
- The four scans equal §23's exactly (the SCAN and UNK rows, timings aside): core.vs 4,666 unknown calls, `any` 2,431,
  "pure" 386; reader.vs 151, macros.vs 170, analyzer.vs 4,429; the cell map's four summary lines unchanged. A
  binding's value changes no callee's resolution, as the amendment expected.

## 25. A seventh batch: 35 rows, and three names the "Not rows" list had wrong

Source only, as §17 to §23. The spec's 11:30 PM ET amendment (`dae4ed0a7`, committed 11:30:28 PM; its header said
11:31) held the expected delta before the source edit; the rows and pins are `4a6473e52`. Each row names the kernel body it was declared from (program_runtime.vs at
`4a6473e52`; an export `{:export "prog:vs.core/<name>"}`, or a ground row `["u.f<n>" "<name>" "<fn>"]`):

| class | names | the kernel body read |
|---|---|---|
| 1 | `rt-vec-in?` :33609, `rt-finite?` :30155, `rt-bool?` :30148, `rt-float?` :30142, `rt-int32?` :30139, `rt-mfn?` :31670, `rt-regex?` :33624, `rt-ns?` :92062, `rt-xf?` :30214, `rt-seqview?` :29914, `rt-map-entry?` :91915, `rt-bin?` :94745, `rt-long?` :91841, `rt-cons?` :92098, `rt-vfn?` :30285, `rt-tuple?` :91839, `rt-array-map?` :91910, `rt-same?` :95596 | `box_bool` of a read: an index below `vec_count`; `$isfin_raw` (a negative handle traps: partiality); a tag word at +0 (`$rgxp`, `$nspp`, `$binp`, `$vfnp`, `$fobjp` + 'mfn '); `$seqp`, `$mentp`, `$lngp`, `$cons_listp`, `$tupp`, `$aord_live` (header fields read); identity |
| 1 | `rt-ch-code` :30087, `rt-bin-len` :94763, `rt-xf-kind` :30218, `rt-trunc-div` :29892, `rt-str-find-last` :33580, `rt-isint?` :30153, `rt-fc` :33592 | a word read boxed by `cbox_i32` (a value of another kind is refused: a trap or the cast's exception, partiality); `$cpnum` of the truncated quotient; `$cs_find_last`'s index; `$isint` (a BOOL); `$fc`, the body `scope-form-count`'s ground row binds |
| 1 | `type-byte` (bare), `vs.core/alength` | ground rows :96679 → `$k7tb` (:9518 → `$k7tb0` :9501, a type byte read) and :96634 → `$alen` (:8989 → `$len_any` :8944: a builder's, a form's, a string's or a vector's count; a value with none is refused with `count`'s exception) |
| 2 | `vs.core/aget`, `rt-fnth` :33593, `rt-xf-arg` :30219, `rt-ns-name` :92064 | ground row :96807 → `$aget1` (:12193: an element of a builder, a form or a kernel vector, nil past the end); `$fnth` (`form-nth`'s body); the descriptor's argument slot (+20); the namespace's name slot (+24) |
| 3 | `rt-map-entry` :91914 | `$ment`: a new two-element vector, k and v pushed into it |
| 6 | `rt-sorted-map0` :23647, `rt-sorted-set0` :23652 | `$khm0`, a new empty map, its flag byte (+325) set |
| 16 | `rt-volatile-new` :31514 | `$katom_mint`, header written, the slot holds v (`tally_hold`), as `rt-atom-new`'s `$katom` |

**A correction to the spec's "Not rows".** It said `aget` / `alength` were host and emitter spellings with no `prog:`
export, and `type-byte` had none. True of the export, but each has a ground row, and §20 named the ground rows as the
discriminator (`grep -n '\["u\.[a-z0-9]*" "aget" ' program_runtime.vs`). Searched the same way: `i32`, `i64`,
`frame-slot-offset`, `frame-count` and `line-view?` have no ground row, so they stay as the spec lists them. A
program's `aget` is not the ground row: core.vs's `prog--aget--2` (:10028) reads it through `rt-aget-door`, a map's
`-c2-get3` and an AIOOBE check. So `aget` and `alength` are keyed `vs.core/` (a bare call in `vs.core` reaches them
through `eo-bare-class`), not bare. `type-byte` is an intern-table leaf (intern.vs:381; analyzer.vs `"a runtime leaf of
the intern table"`) and is keyed bare, as `form-count` is.

Left out, each for its body: `rt-set-assoc`, `rt-map-dissoc`, `rt-coll-map-has?` (`$scanon` orders a sorted root by
its comparator, which may be a program fn); `rt-hm-get3` (its sorted and keyword legs, not read through); `rt-vpop` (`$pg_vec_pop`, a `$pm_enter`
retry loop, not read through); `rt-byte` (`$mklit` makes a 1-byte text leaf; what `byte` answers there is not read); `rt-str-hash32`
(`$str_flat`, not read); `rt-dbl-bits` (`$dbl_cache`, a cache this vocabulary has no name for); `rt-setof` (`$setof`
over a seqable, not read for a lazy argument); `rt-clo?` (`closures/clo-is`, not read).

**The session check** (`session-roster187.txt`; one fresh session, 11:40:49–11:49:08 PM ET, rc 0, 499 s, no native
compile; the section exactly as in the tree, lines 7550–9711). A first attempt (11:32:38–11:40:33 PM ET, 475 s) is
void: the scratch request file dropped its header's `(defn make-list …)` line, three section forms did not load, and
the rest failed after them. A scratch-driver error, not the product's; charged here as 475 s lost.

- effect rows 13 deftests / 184 assertions (the roster's 53), ownership 6 / 35, the cell map's 9: **228 passed, 0
  failed**, no E row, as expected. The five pins held as written: `(vs.core/aget a i)` is `effect 2 -` · `own 2 b,b
  -> alias:0.*`; `rt-map-entry` `effect 2 alloc` · `own 2 c,c -> fresh`; `rt-volatile-new` `effect 1 alloc` · `own 1
  c -> fresh`; `rt-sorted-map0` `effect 0 alloc` · `own 0 - -> fresh`; a bare `(type-byte x)` in `u3.leaf` `effect 1
  -` · `own 1 b -> scalar`.

**What they move:**

| file | unknown calls | distinct names | entries holding `any` | entries projecting "pure" |
|---|---|---|---|---|
| core.vs as `vs.core`, 152 → 187 rows | 4,666 → **4,202** | 933 → 898 | 2,431 → **2,395** of 2,837 | 386 → **419** |
| macros.vs | 170 → **166** | 72 → 70 | 435 | 197 |
| analyzer.vs | 4,429 → **4,428** | 619 → 618 | 1,006 | 446 |
| reader.vs | 151, unchanged | 78 | 54 | 24 |

- **The names, counted exactly** (`eo-unk-count`, before → after): all 35 read 0 after. Before: `aget` 123, `alength`
  84, `type-byte` 44, `rt-vec-in?` 18, `rt-str-find-last` 11, `rt-bool?` 11, `rt-xf-arg` 10, `rt-ns-name` 10, and 27
  more with 1 to 9 each (`session-roster187.txt` §2): 464 in all. The fall is exactly 464, so no other name moved.
- **Against the expectation, core.vs fell by more than expected** (about 446): by 464, so the expectation was low by
  18. The premise for excluding five names was wrong. `rt-int32?`, `rt-ns?`, `rt-bin?`, `rt-array-map?` and `rt-fc`
  are the first names of their `declare`s, so the scan driver registers them and calls resolve to `vs.core/<name>`.
  The spec assumed, from §23's `rt-struct-alloc-t`, that such calls read 0. They read 24: `eo-var-verdict`
  (analyzer.vs) answers through `f1-qverdict`, which says "pure" for four `vs.core/` names only (`rt-typed-t`,
  `rt-struct-alloc-t`, `rt-struct-set-mut`, `rt-struct-get`). Without a verdict the call is unknown. The other 27
  `rt-` names read 189 for 169 text calls (1.12 a call, against §17's 1.156).
- **macros.vs and analyzer.vs moved by a few calls, as expected**, though by names the expectation did not name:
  macros.vs calls `vs.core/rt-int32?` three times and `vs.core/rt-ch-code` once (:6121-6122, :6741, :6743), and
  analyzer.vs calls `vs.core/rt-ch-code` once (:15941). Their `aget` (macros.vs 6) is keyed `vs.macros/`, so it is
  unchanged, as expected.
- The scan's "top" column fell 466 → 444.

## 26. An eighth batch: the slab frame family, a frame's slot read as a cell

Source only, as §17 to §25. The spec's 11:53 PM ET amendment (`f506cb2a0`, committed 11:53:22 PM; its header said
11:59 by a misread clock, corrected with this section) held the expected delta before the source edit; the rows and
pins are `5b54149ab`.

These eight are compiler intrinsics with no `prog:` export and no ground row (§25's search). The emitter lowers them in
place, in every namespace that calls them as a head (`unresolved-served?`, analyzer.vs, through
`vs.jit-wasm/w5-intrinsic-callee?`, jit_wasm.vs:19314-19315). So the lowering is the body each row is declared from,
and each is keyed bare:

| class | names | the body read (backend.vs at `5b54149ab`) |
|---|---|---|
| 12 | `frame-slot-offset`, `frame-slot-string` | :4407-4408: an `i32-load` of the slot's address (`d-w6z-emit-frame-slot-addr`) — the slot's content |
| 23 | `frame-slot-int` | the same load, typed as a raw i32 (0x7f) |
| 28 | `frame-set-slot-int`, `frame-set-slot-offset`, `frame-set-slot-string` | :4409-4442: the frame operand held, an `i32-store` into the slot (the value through the tally's frame-store rule, `w5-sc-fi-store`, when scoped; a raw i32 plainly), the frame answered (`held + 0`) |
| 6 | `frame-create` | program_runtime.vs:9734 `prog:frame-create/2` → `$fcre`: a new block, its typekey, FORM mark and count written, every slot set to nil ("the slots are the builder's fields", rule 12) |
| 1 | `frame-count` | :4443-4444: an `i32-load` of the header's count @+16 |

**Why a slot is a cell and a struct field is a part.** §23 reads `rt-struct-get` as class 2, a part, since only a
generated constructor writes a struct's fields before it is answered (F1's `f1-qverdict` says so for
`rt-struct-set-mut`). Frames are written after they are built: core.vs:1460-1464 and :1483-1487 build a lazy seq's
frame, then overwrite its slot 0 with a thunk and its slots 1 and 2 again. So a frame slot is read the way a cell is,
with class 12 (`deref`'s reading: the cell read, its content out) and class 23 (the cell read, a scalar out). A read
through a parameter is `r:p0`, which F1's projection counts as impure where `any` was before, and a frame the reading
fn built is masked as every frame-local cell is.

**The session check** (`session-roster195.txt`; one fresh session, 11:54:32 PM–12:02:44 AM ET, rc 0, 492 s, no native
compile; the section exactly as in the tree, lines 7550–9721):

- effect rows 13 deftests / 187 assertions (the roster's 56), ownership 6 / 35, the cell map's 9: **231 passed, 0
  failed**, no E row, as expected. The three pins held as written: `(frame-slot-offset fr i)` is `effect 2 read-cell
  r:p0` · `own 2 b,b -> alias:0.@`; `(frame-set-slot-offset fr i v)` is `effect 3 write-cell w:p0` · `own 3 c,b,s ->
  alias:0`; a frame built, written and answered, `(let [b (frame-create 1 2)] (frame-set-slot-offset b 0 a) b)`, is
  `effect 1 alloc` · `own 1 c -> fresh`.

**What they move:**

| file | unknown calls | distinct names | entries holding `any` | entries projecting "pure" |
|---|---|---|---|---|
| core.vs as `vs.core`, 187 → 195 rows | 4,202 → **3,992** | 898 → 892 | 2,395 → **2,386** of 2,837 | 419 → **427** |
| reader.vs, macros.vs, analyzer.vs | 151, 166, 4,428: unchanged | 78, 70, 618 | 54, 435, 1,006 | 24, 197, 446 |

- **The names, counted exactly** (`eo-unk-count`, before → after): `frame-slot-offset` 79 → 0, `frame-set-slot-int`
  39 → 0, `frame-slot-int` 38 → 0, `frame-set-slot-offset` 37 → 0, `frame-create` 19 → 0, `frame-count` 8 → 0;
  `frame-slot-string` and `frame-set-slot-string` 0 (no call in the four files): 220 in all.
- **Against the expectation, core.vs fell by less than expected** (about 227, "no less than 200"): it fell by 210,
  inside the band, so the expectation was high by 17. Two parts. `frame-create` and `frame-count` read 27 for their
  30 text calls, not the 34 estimated (0.9 a call, against batch 7's 1.12). And other names rose by 10, as in §20:
  among the 30 names the session's answer shows, `rt-str1` 59 → 61, `flat-map?` 32 → 33 and `prog-h-reduced?` 26 →
  28; the other 5 are below the answer's cut. The cause was not isolated by a run. §20's reading of the same shape
  holds: the count is of readings, and a loop's fixed point takes more turns once its values are known.
- The scan's "top" column (entries reading `any` alone, no cell, a shared result) fell 444 → 407.

## 27. A ninth batch: intern-table leaves and heap-class tests called bare

Source only, as §17 to §26. The spec's 12:11 AM ET amendment (`c36c8c78d`, committed 12:11:55 AM; its header said
12:12, corrected in `b6615d4bc`) held the expected delta before the source edit. `b6615d4bc` (12:13:34 AM, before the
run) corrected its analyzer.vs basis: the scans read a copy of analyzer.vs fixed since §20, which has 65 text calls of
these names, not the tree's 69. The rows and pins are `5dce6139c`.

Each of the 16 is a name the corpus calls bare and no corpus file defines (`grep` of `(defn|declare|def|defmacro) <name>`
in core.vs, analyzer.vs, reader.vs and macros.vs: no match). Eleven are intern-table leaves (intern.vs's rows;
analyzer.vs's `"a runtime leaf of the intern table"` list); five are the emitter's heap-class tests, which have no
intern row and are compiler intrinsics (`vs.jit-wasm/w5-intrinsic-callee?`, jit_wasm.vs:19318-19319). Each is keyed
bare and declared from its lowering:

| class | names | the body read (backend.vs at `5dce6139c`) |
|---|---|---|
| 1 | `polymorphic-count` | :3242, the form-count arm: the slab form's count (intern.vs:187 "slab FORM count@+16") |
| 1 | `js-string?` | :3136, `d-emit-typekey-pred` over STRING |
| 1 | `quote-not-object?` | :3142, `d-emit-typekey-pred` over the scalar type-key set |
| 1 | `js-array?`, `quote-array?`, `reader-array?` | :3161, `d-emit-typekey-pred` over LIST / VEC / MAP / SET |
| 1 | `object-or-form?` | :3158, `d-w6k-emit-is-object` |
| 1 | `ref-instance?` | :3528, `d-w6k-emit-is-ref` (the memory.size guard is the test) |
| 1 | `cons-instance?`, `lazy-seq-instance?`, `eof-sentinel?`, `skip-sentinel?`, `splice-marker?` | :3530-3538, `d-emit-heapclass-pred-x` |
| 1 | `string-ends-with?` | :3684, `runtime_ends_with_p` (str-fi + 4), a boxed boolean |
| 1 | `js-nan?` | :3773, `f64.ne` of the value with itself (a non-raw operand outside a host frame gaps the frame: no body there) |
| 6 | `string-concat-3` | :3679, `d-emit-strfn-concat`: a right fold of `runtime_str_flat`, whose result is "a fresh STRING_LEAF holding a's bytes followed by b's bytes" (runtime.vs:1571-1580), a rope operand flattened into it |

**The session check** (`session-roster211.txt`; one fresh session, 12:14:08–12:24:10 AM ET, rc 0, 602 s, no native
compile; the section exactly as in the tree, lines 7550–9733):

- effect rows 13 deftests / 191 assertions (the roster's 60), ownership 6 / 35, the cell map's 9: **235 passed, 0
  failed**, no E row, as expected. The four pins held as written: `(ref-instance? x)`, `(polymorphic-count f)` and
  `(eof-sentinel? x)` are each `effect 1 -` · `own 1 b -> scalar`; `(string-concat-3 a b c)` is `effect 3 alloc` ·
  `own 3 b,b,b -> fresh`.

**What they move** (each file scanned under the 195-row roster, then the 211-row one, in the same session):

| file | unknown calls | distinct names | entries holding `any` | entries projecting "pure" | "top" |
|---|---|---|---|---|---|
| core.vs as `vs.core` | 3,992 → **3,961** | 892 → 889 | 2,386 → **2,381** of 2,837 | 427 → **432** | 407 → 407 |
| reader.vs as `vs.reader` | 151 → **121** | 78 → 72 | 54 → **52** of 115 | 24 → **26** | 4 → 4 |
| analyzer.vs as `vs.analyzer` | 4,428 → **4,358** | 618 → 612 | 1,006 → **997** of 1,519 | 446 → **455** | 71 → 69 |
| macros.vs (no call of any of them) | 166, unchanged | 70 | 435 | 197 | 22 |

- **The names, counted exactly** (`eo-unk-count`, before → after): core.vs — `ref-instance?` 24, `quote-not-object?`
  4, `js-array?` 3: 31 → 0. reader.vs — `reader-array?` 8, `skip-sentinel?` 8, `eof-sentinel?` 6, `js-string?` 3,
  `js-nan?` 3, `splice-marker?` 2: 30 → 0. analyzer.vs — `polymorphic-count` 28, `js-string?` 18,
  `string-ends-with?` 9, `string-concat-3` 7, `js-array?` 4, `object-or-form?` 4: 70 → 0. `quote-array?`,
  `cons-instance?` and `lazy-seq-instance?` count 0 in every file (no corpus call). 131 in all.
- **Against the expectation, every file fell inside its band.** core.vs fell by 31, expected about 32 and no less
  than 24: under by 1, as `js-array?` and `quote-not-object?` read 7 for their 7 text calls (1.0 a call), not the
  estimated 8. reader.vs fell by 30, expected about 33 and no less than 22: under by 3, as its 7 text calls read 8
  (1.14 a call), not 11 (the 1.57 of its visible names). analyzer.vs fell by 70, expected 65 to 104, at 1.08 a call.
- **Unlike §20 and §26, no other name rose.** Each file's fall equals its batch names' count exactly (core.vs 3,992 −
  31 = 3,961; reader.vs 151 − 30 = 121; analyzer.vs 4,428 − 70 = 4,358).

## 28. A tenth batch: 31 vs.core leaves, and class 2's 3-operand defaults

Source only, as §17 to §27. The spec's 12:53 AM ET amendment (`2faa4bd53`, committed 12:54:07 AM) held the expected
delta before the source edit; the rows, the class 2 change and the pins are `0e1cb6728`; the default pin's correction
is `05317b7af`.

**Where the names came from.** r17's answer showed core.vs's 30 most-read unknown callees. r18 (12:46–12:51 AM ET, 320
s, no source change; scratch helper `eo-unk-slice`) listed ranks 31–130 under the 211-row roster. The batch keeps the
names with no corpus definition (core.vs's `declare` lines aside) and a `prog:vs.core/` export or a ground row in
program_runtime.vs, and classes each as the core fn of the same shape (`eo-core-class`, analyzer.vs:8139):

| class | names | the body read (program_runtime.vs) | the core fn it matches |
|---|---|---|---|
| 1 | `num-gt`, `num-le` | :4657-4658 `$pcmpf` | `num-lt` (a row) |
| 1 | `num-bor`, `num-shl` | :4699, :4702 `$n_bitop` | `num-band` (a row), `bit-or` |
| 1 | `rt-addr`, `rt-blob-off` | :33338 `cbox_i32 x`; :31309 a string's bytes offset | a number |
| 1 | `rt-int` | :29897 the number, or a new one | `int` |
| 1 | `rt-state-fcount`, `vector-count` | :33453 `$fc`; ground row `k7cnt` | `rt-fc`, `count` |
| 1 | `rt-map-has?` | :30131 `$k7kp` | `contains?` |
| 2 | `vector-nth-arm` | `k7vnth2` / `k7vnth3` (:10474-10498): an element of a kernel vector; the 3-operand form answers `nf` past the end | `nth` |
| 2 | `rt-hm-get3`, `hash-map-get-arm` | :30547; `k7_hmget`: a value, or `nf` on a miss | `get` |
| 2 | `rt-clo-name` | :30288 the closure's name slot, or nil | a part |
| 2 | `rt-aget1` | `aget1` (:12193): an element, nil past the end | `aget` (a row) |
| 3 | `rt-xf-new` | :30198 a new 24-byte block holding its argument (`tally_hold a`) | a new block holding its args |
| 3 | `rt-vfn` | :26244 `vfn_new f nf`, a new fn object holding its fn | as above |
| 3 | `rt-setof`, `rt-vslice` | :30468 `setof`; :30738 `pg_vec_slice` | `set`, `subvec` |
| 4 | `rt-map-assoc`, `rt-map-dissoc`, `rt-set-assoc`, `rt-vconj-lin`, `rt-lconj`, `rt-transient` | :30013, :31580, :30000, :30467, :29990, :30528 | `assoc`, `dissoc`, `conj`, `transient` |
| 6 | `rt-xf-new-n`, `rt-cs-split`, `rt-byte`, `rt-acc-sized` | new blocks from reads | `str`-like |
| 13 | `rt-atom-write!` | `kwrite` (:21451): the atom's cell written by CAS, the new value held first; it answers the displaced value, already dropped, which no call site reads | `reset!` |
| 29 | `rt-stream-set!` | :92194 a slot written under the store rule, the value answered | `rt-acc-set` (a row) |

**The class 2 change.** Class 2 joins a third-argument default into the result for `get`, `nth` and `get-in` alone
(analyzer.vs, `eo-class-call`'s `dflt`). `vector-nth-arm`, `rt-hm-get3` and `hash-map-get-arm` answer their third
argument on a miss, so the condition names them too. Without it, their rows would say the result is only a part of
argument 0, and a caller could treat the default as still its own.

**Not rows, read:** `js/kr.runtime_deref` (a `js/` name: interop, unknown by the resolution rule); `cons-cell` (a host
stub of `.unresolved-callees`, core.vs:2148-2150, no body); `rt-atom-mark!` (a tally scope keep), `rt-atom-retire!`,
`rt-kstat-free` (a `free_block_off`) and `rt-epoch-pin` (the tally's pin) — ownership describes the tally's holds and
drops and does not restate them; `rt-var-named`, `rt-var-get`, `rt-var-root`, `rt-dyn`, `rt-var-flags` (the var
registry or a var's own words, as `rt-var-find`); `rt-bytes` (it answers an argument when the other is empty, else a
new string); `rt-root-with-meta` (no core class for `with-meta`); `rt-try0` (a call inside a catch, which class 17 does
not read); `strict-equal?` and core.vs's other `defn`s below their callers (forward references).

**The session check** (`session-roster242.txt`; one fresh session, 12:56:00–1:02:47 AM ET, rc 0, 407 s, no native
compile; the section exactly as in the tree, lines 7550–9765):

- effect rows 13 deftests / 196 assertions (the roster's 65), ownership 6 / 35, the cell map's 9: **239 passed, 1
  failed**, no E row. The failure was the `vn3` pin, `(vs.core/vector-nth-arm v i d)`: expected `effect 3 -` · `own 3
  b,b,b -> shared`, measured `effect 3 -` · `own 3 b,b,c -> shared`. The result, `shared` (a part of argument 0 joined
  with argument 2), is the class 2 change; without it the line reads `alias:0.*`. The default's mode was my error: a
  parameter the answer may be whole is consumed (`eo-fate!`, analyzer.vs:7842), as `ident`'s pin holds
  (u3_ownership_test.vs:51, `{:params [:consumed] …}`). The pin now says `b,b,c` (`05317b7af`). The other four new
  pins held as written: `num-gt` `effect 2 -` · `own 2 b,b -> scalar`; `rt-map-assoc` `effect 3 alloc` · `own 3
  c,c,c -> reuse:0`; `rt-stream-set!` `effect 3 write-cell w:p0` · `own 3 b,b,s -> alias:2`; `rt-atom-write!` `effect
  2 write-cell w:p0` · `own 2 b,s -> alias:0.@`.

**What they move:**

| file | unknown calls | distinct names | entries holding `any` | entries projecting "pure" | "top" |
|---|---|---|---|---|---|
| core.vs as `vs.core`, 211 → 242 rows | 3,961 → **3,592** | 889 → 858 | 2,381 → **2,338** of 2,837 | 432 → **474** | 407 → 373 |
| macros.vs as `vs.macros` | 166 → **165** | 70 → 69 | 435 → 434 of 633 | 197 → 198 | 22 → 22 |
| reader.vs, analyzer.vs (no call of any of them) | 121, 4,358: unchanged | 72, 612 | 52, 997 | 26, 455 | 4, 69 |

- **The names, counted exactly** (`eo-unk-count`, before → after, in core.vs): `rt-atom-write!` 23, `vector-nth-arm`
  20, `rt-xf-new` 20, `rt-vfn` 19, `rt-setof` 19, `rt-vslice` 16, `rt-cs-split` 16, `num-gt` 15, `rt-addr` 15,
  `rt-hm-get3` 15, `rt-map-assoc` 14, `rt-vconj-lin` 14, `rt-int` 12, `rt-clo-name` 12, `rt-map-dissoc` 12,
  `rt-state-fcount` 11, `num-bor` 10, `rt-byte` 10, `num-le` 9, `num-shl` 9, `rt-acc-sized` 9, `rt-map-has?` 8,
  `rt-blob-off` 8, `vector-count` 8, `hash-map-get-arm` 8, `rt-set-assoc` 8, `rt-stream-set!` 8, `rt-aget1` 7,
  `rt-lconj` 7, `rt-transient` 7, `rt-xf-new-n` 2: 371 → 0. In macros.vs, `rt-map-assoc` 1 → 0; its two `rt-addr`
  calls read 0 before (no call of either spelling was recorded as unknown).
- **Against the expectation, core.vs fell by 369**, expected about 371 and no less than 359: under by 2. The 31 names
  read the 371 expected (the 369 r17 and r18 showed, `rt-xf-new-n` 2), and the other names rose by 2 net
  (`num-equals` 130 → 127; the rest are below the answer's cut). macros.vs fell by 1, expected about 3: over by 2, as
  its `rt-addr` calls were never unknown.
- **The re-check** (`session-roster242-pin.txt`; tests only, one fresh session, 1:03:48–1:05:55 AM ET, rc 0, 127 s; the
  tree at `05317b7af`): effect rows 196 (the roster's 65), ownership 35, the cell map's 9: **240 passed, 0 failed**,
  no E row. The corrected pin reads `effect 3 -` · `own 3 b,b,c -> shared`.

## 29. An eleventh batch: js/ heads a ground row binds, a class 30, and 13 vs.core leaves

Source only, as §17 to §28. The spec's 1:21 AM ET amendment (`9f70f31fa`, committed 1:21:29 AM) held the expected
delta before the source edit; the rows, the two changes and the pins are `727bdda66`. The amendment corrects my 1:18 AM
check-in, which said core.vs's roster was at its end with only leaves of about 7 calls left. That understated what
remained: r18's ranks 31–130 still held leaves I had skipped unread (10 to 17 calls each), and `js/kr.runtime_deref`,
61 calls, which I had put out of reach as interop.

**The `js/` change.** `eo-call` read every `js/` head with no Clojure resolution as interop, `any`. program_runtime.vs's
ground rows bind some `js/kr.*` spellings to kernel leaves by name (:96591-96595, :96821), the discriminator §25 used
for `vs.core/` names. Now a `js/` head whose spelling has a roster row reads that row (analyzer.vs:9289); every other
`js/` head is `any`, as before.

**Class 30.** A leaf that throws its argument reads as `throw`'s own arm does (analyzer.vs:9041: the throw label, the
argument escapes, no answer). Its one row is `rt-rethrow`.

| class | names | the body read (program_runtime.vs) | the core fn it matches |
|---|---|---|---|
| 12 | `js/kr.runtime_deref` | ground row `kderef` (:96594): the atom's version read and kept by the open scope | `deref` |
| 1 | `js/kr.runtime_atom_p`, `js/kr.runtime_volatile_p` | `katomp`, `kvolp` (:96591-96592): a tag test | a boolean |
| 1 | `js/kr.runtime_box_i32` | `kboxi` (:96595): a number | a number |
| 1 | `vs.core/__vs-amContains` | `k7kp` (:96790) | `contains?` |
| 2 | `vs.core/list-peek-arm` | `lpeek` (:96589) | `peek` |
| 2 | `vs.core/__vs-amGetArm` | `k7amget` (:96794): a value, or nil | `get` |
| 3 | `vs.core/__vs-hmKeysArm`, `vs.core/__vs-amKeysArm` | `k7keys` (:96740-96741) | `keys` |
| 3 | `vs.core/__vs-setSeqArm`, `vs.core/__vs-listSeqArm` | `setseq`, `listseq` (:96575-96576): a new vector of the items | `seq` |
| 24 | `vs.core/rt-strput` | :33620 `rt_strput r p c`: `c`'s bytes copied into `r`'s buffer, a count answered | a cursor write |
| 28 | `vs.core/rt-arr-kind!`, `vs.core/rt-cons-mark!` | :91422, :92090: a word of the first argument written in place, the argument answered | a slot write |
| 30 | `vs.core/rt-rethrow` | :33442 `(wasm/throw f1gap e)` | `throw` |

**Not rows, read:**
- `js/kr.runtime_cas_BANG` (`kcas`, :96821): it writes the cell, holds its third argument and answers a boolean, and no
  class has that shape.
- `rt-lzv` and `rt-afn` (`$pitems`): each can realize a lazy seq's head, which runs program code, as `rt-items` can.
- `rt-ns-of`: it interns into the intern table, a cell this vocabulary cannot name.
- `rt-str-char-at`: it answers a scalar or its third argument, and no class answers that.
- `cons-rest`, `conj-slab-arm`, `u8`, `path-read`, `close`, `ir-type-key`: no body in the tree. The first two are
  `.unresolved-callees` rows.
- core.vs's own `defn`s among ranks 31–130 (`line-view-vec`, `coll-node?`, `flat-map->map`, `-atom?`, …): forward
  references.

**The session check** (`session-roster257.txt`; one fresh session, 1:22:45–1:28:59 AM ET, rc 0, 376 s, no native
compile; the section exactly as in the tree, lines 7550–9791):

- effect rows 13 deftests / 201 assertions (the roster's 70), ownership 6 / 35, the cell map's 9: **245 passed, 0
  failed**, no E row. The four new pins held as written:
  - `(js/kr.runtime_deref a)`: `effect 1 read-cell r:p0` · `own 1 b -> alias:0.@`;
  - `(vs.core/rt-strput r p c)`: `effect 3 write-cell w:p0` · `own 3 b,b,b -> scalar`;
  - `(vs.core/__vs-hmKeysArm m)`: `effect 1 alloc` · `own 1 c -> fresh`;
  - `(vs.core/rt-rethrow e)`: effect line `effect 1 throw`, its parameter `:shared`.

  The amendment said "(69)" for the roster test. That counted pins, and `rt-rethrow`'s pin holds two assertions, so the
  roster is 70. The total it named, 245, was right.

**What they move:**

| file | unknown calls | distinct names | entries holding `any` | entries projecting "pure" | "top" |
|---|---|---|---|---|---|
| core.vs as `vs.core`, 242 → 257 rows | 3,592 → **3,417** | 858 → 843 | 2,338 → **2,333** of 2,837 | 474 → **476** | 373 → 357 |
| reader.vs, macros.vs, analyzer.vs (no call of any of them) | 121, 165, 4,358: unchanged | 72, 69, 612 | 52, 434, 997 | 26, 198, 455 | 4, 22, 69 |

- **The names, counted exactly** (`eo-unk-count` in core.vs, under the 242-row roster, then the 257-row one):
  - `kr.runtime_deref` 61, `rt-rethrow` 17, `__vs-amGetArm` 16, `rt-arr-kind!` 11, `rt-strput` 10, `__vs-hmKeysArm` 10;
  - `__vs-setSeqArm` 9, `__vs-amKeysArm` 8, `__vs-amContains` 8, `rt-cons-mark!` 7, `__vs-listSeqArm` 7;
  - `list-peek-arm` 6, `kr.runtime_box_i32` 2, `kr.runtime_atom_p` 1, `kr.runtime_volatile_p` 1.

  Together, 174 → 0. `kr.runtime_cas_BANG`, kept out, read 10 under both.
- **Against the expectation, core.vs fell by 175**, expected about 174 and no less than 160: over by 1. The 15 names
  read the 174 expected. The other names fell by 1 net, below the answer's cut of 30 (the 29 names shown are
  unchanged), so it is not named.
- **Two readings of the open names, corrected in the spec's step 2 with this record:**
  - The not-rows paragraph called `line-view?` a host and emitter spelling with no export and no ground row. It is a
    core.vs `defn` (:19944, declared :351) below its first call (:483): a forward reference, `any` by §2.1.
  - Reading r21's 30 most-read names for the open-rows paragraph, I first wrote `js/Array.isArray` as interop with no
    ground row. It has one (`isarr`, program_runtime.vs:96639), so it is an open row. I corrected that before the
    commit; the twelfth batch takes it.

## 30. A twelfth batch: the corpus's other js/ heads a ground row binds, a bare aget, two macros.vs leaves

Source only, as §17 to §29. The spec's 1:36 AM ET amendment (`0cb67b93c`) held the expected delta before the source
edit; the rows and the pins are `17ffc159e`. The names came from program_runtime.vs's `js/` ground rows (every one the
corpus calls, counted in the text) and r21's macros.vs answer.

| class | names | the body read (program_runtime.vs) | the core fn it matches |
|---|---|---|---|
| 1 | `js/Array.isArray` | ground row `isarr` (:96639; body :5449): a tag test, 0 or 1 | a boolean |
| 1 | `js/Number.isFinite`, `js/Number.isNaN` | `isfin`, `isnan` (:9236, :9258): a BOOL box | a boolean |
| 1 | `js/Object.is` | `k7objis` (:9685): a BOOL box | `identical?` |
| 1 | `js/Math.trunc`, `js/Math.abs` | `mtrunc`, `mabs` (:9263, :9294): a number, the argument or a new one | `rt-int` (a row) |
| 1 | `vs.form-runtime/isNumberForm` | ground row `isnumf` (:96753): a tag test | `number?` |
| 2 | `aget`, bare | an intern.vs leaf (:278, `0x0058`); the ground row binds the bare spelling to `aget1` (:96807): an element, or nil. The emitter reads `aget`, `clojure.core/aget` and `vs.core/aget` as one (jit_wasm.vs:6105) | `vs.core/aget` (a row) |
| 6 | `vs.reader-host/keyword` | ground row `kw2` (:96763): a new keyword block of the name's bytes, or of the namespace's and the name's; nothing interned | `str`-like |

**Why a bare `aget` read `any`.** A bare name no namespace defines resolves through `clojure.core/` (`f1-qname`,
analyzer.vs:7057, `nsc-core-referred?`), and `eo-core-call` reads it through `eo-bare-class`: the bare row, else the
current namespace's spelling. The `vs.core/aget` row met only the second, in `vs.core`. So core.vs's 86 `aget` calls
read a row and macros.vs's and analyzer.vs's did not.

**Not rows, read:** `vs.core/rt-reader-meta-form` (`rdmf`, :5199, reads the reader's meta table, slot 460, a cell this
vocabulary cannot name); `vs.reader/keyword-ns` (a reader.vs `defn`: a required namespace's name, step 5's transport);
`js/kr.runtime_cas_BANG` (as §29).

**The session check** (`session-roster266.txt`; one fresh session, 1:46:16–1:55:17 AM ET, rc 0, 541 s, no native
compile; the section exactly as in the tree, lines 7550–9803):

- effect rows 13 deftests / 204 assertions (the roster's 73), ownership 6 / 35, the cell map's 9: **248 passed, 0
  failed**, no E row. The three new pins held as written:
  - a bare `(aget a i)` in `u3.leaf`: `effect 2 -` · `own 2 b,b -> alias:0.*`;
  - `(js/Array.isArray x)`: `effect 1 -` · `own 1 b -> scalar`;
  - `(vs.reader-host/keyword n s)`: `effect 2 alloc` · `own 2 b,b -> fresh`.

**What they move:**

| file | unknown calls | distinct names | entries holding `any` | entries projecting "pure" | "top" |
|---|---|---|---|---|---|
| core.vs as `vs.core`, 257 → 266 rows | 3,417 → **3,397** | 843 → 840 | 2,333 → **2,332** of 2,837 | 476 → 476 | 357 → 357 |
| macros.vs as `vs.macros` | 165 → **140** | 69 → 60 | 434 → **202** of 633 | 198 → **394** | 22 → 7 |
| analyzer.vs as `vs.analyzer` (the scanned copy) | 4,358 → **4,349** | 612 → 610 | 997 → **996** of 1,519 | 455 → **456** | 69 → 69 |
| reader.vs (no call of any of them) | 121: unchanged | 72 | 52 | 26 | 4 |

- **The names, counted exactly** (`eo-unk-count`, under the 257-row roster, then the 266-row one; a head as written,
  without `js/` or its namespace):
  - core.vs: `Array.isArray` 18, `Number.isFinite` 1, `Math.trunc` 1: 20 → 0.
  - macros.vs: `aget` 6, `Object.is` 4, `isNumberForm` 4, `keyword` 3, `Number.isFinite` 3, `Math.abs` 2,
    `Array.isArray` 1, `Number.isNaN` 1, `Math.trunc` 1: 25 → 0.
  - analyzer.vs: `keyword` 8, `aget` 1: 9 → 0.

  `kr.runtime_cas_BANG`, kept out, read 10 in core.vs under both.
- **Against the expectation, every file landed on its point estimate.**
  - core.vs fell by 20 (expected about 20, no less than 18).
  - macros.vs fell by 25 (expected about 25, no less than 20).
  - analyzer.vs fell by 9 (expected about 9; the band was 0 to 9, as r21's answer did not show the names).
  - reader.vs is unchanged.

  The other names moved by 0 net in every file.
- **macros.vs's `any` entries halved.** That is read in the source, not measured apart. `-strict-eq`
  (macros.vs:354-363) is written over `js/Object.is`, `js/Number.isNaN`, `js/Number.isFinite` and `js/Math.abs`.
  `-val-eq` calls it, and 938 lines of macros.vs call `-val-eq`. So one unknown head in that leaf made every caller
  of `-val-eq` `any`.

## 31. A thirteenth batch: 15 vs.core leaves, and the rule that a comparison is a read

Source only, as §17 to §30. The spec's 2:00 AM ET amendment (`48a6c5962`) held the expected delta and the rule before
the source edit; the rows and the pins are `9f94e3848`. The names are r22's ranks 31–130, each read in
program_runtime.vs.

| class | names | the body read (program_runtime.vs) | the core fn it matches |
|---|---|---|---|
| 1 | `num-cast` | `fa3cast` (:4319): its argument, or a not-a-number error | a number |
| 1 | `num-bxor`, `num-bandn` | `n_bitop` (:4700-4701) | `num-band` (a row) |
| 1 | `rt-extcid-core`, `rt-persisted?` | :33346 a constant; :30652 a flag bit of a map | a scalar |
| 1 | `char-code-at-0` | ground row `cc0` (:96664): a char code | a number |
| 1 | `rt-coll-map-has?` | :30501, through `scanon` | `contains?` |
| 3 | `rt-map-keys` | `k7keys` (:30472) | `keys` |
| 3 | `rt-array-zipmap`, `rt-hash-zipmap` | `zipmap_o` (:91908-91909) | `zipmap` |
| 3 | `rt-fobj-jxt` | :30276, a new block holding its argument | a new block holding its args |
| 4 | `rt-coll-map-dissoc` | :30488, through `scanon` | `dissoc` |
| 6 | `rt-scatn` | :33517, a new string of its arguments' text (`coerce_str`, :9082, takes strings, nil, numbers and booleans and traps on anything else) | `__vs-strConcat` (a row) |
| 7 | `rt-nano-time` | :24932, a clock read | `rand` |
| 17 | `rt-calln` | `calln` (:26442): its first argument called with the items of its second | `apply` |

**The rule that a comparison is a read.** I found it reading `rt-coll-map-has?`. A sorted root's lookup goes through
`scanon` (:23344) or `skey` (:23422), whose index descent calls the root's comparator (`sidx_lookup` → `ucmp` →
`pcall2`, :23318). That comparator can be a program fn. Eight rows already read a leaf on that path as a read:
- `rt-map-has?` and `__vs-amContains` (`k7kp`, :10254);
- `hash-map-get-arm` (`k7hmget` → `k7_hmget`, :10417, :10400);
- `rt-hm-get3` (`pm_hm_get3`, :30547, through `skey`);
- `rt-passoc` (`passoc`, :25407);
- `rt-set-assoc`, `rt-map-assoc`, `rt-map-dissoc` (:30000, :30013, :31580).

The core class table reads `compare` and `contains?` (1), `get` (2), `assoc` and `dissoc` (4) the same way: F1's
verdicts, which `the-gates-answers-are-reproduced` holds. The spec had said only that a body that can run program code
is not a row, which those rows did not follow. It now says what they do: a comparator a sorted root holds is read as
`compare` is, and the program-code rule is about a value's own code a leaf runs — printing it, realizing it, a hook
called by name. No row carries a comparator's effects. The 2:14 AM ET check-in told the coordinator, since unit 4
reads these rows.

**Not rows, read:**
- `rt-trap` (:29901): a trap, it never returns, and no class says that.
- `rt-txn`, `rt-txn!` (:92206-92207): the thread's transaction cell.
- `rt-win-fresh?` (:31565): the store window's clock stamp.
- `rt-u1-lazy-off` (:31647): a global word.
- `rt-var-name` (:92228): a var's own word, as `rt-var-flags`.
- `rt-bin-of` (:94748): its argument or a new block, as `rt-bytes`.
- `rt-first-char` (:23639): a scalar after a rope's copy, an allocation no class pairs with a scalar.
- `rt-sorted-by` (:91923): it builds the index by calling its comparator argument now.
- `js/Error.`, `js/TypeError.`: no ground row; the emitter rewrites the constructor (core.vs:1150), unread here.
- `js/Array.of`, `host-lazy-realize`, `conj-slab-arm`: `.unresolved-callees` rows.
- core.vs's own `defn`s among the ranks: forward references.

**The session check** (`session-roster281.txt`; one fresh session, 2:10:06–2:18:12 AM ET, rc 0, 486 s, no native
compile; the section exactly as in the tree, lines 7550–9825):

- effect rows 13 deftests / 208 assertions (the roster's 77), ownership 6 / 35, the cell map's 9: **252 passed, 0
  failed**, no E row. Each new pin compares a leaf's summary lines with the core fn's, and each pair reads:
  - `rt-coll-map-has?` and `contains?`: `effect 2 -` · `own 2 b,b -> scalar`;
  - `rt-coll-map-dissoc` and `dissoc`: `effect 2 alloc` · `own 2 c,c -> reuse:0`;
  - `rt-nano-time` and `rand`: `effect 0 io` · `own 0 - -> scalar`;
  - `rt-calln` and `apply`: `effect 2 - latent=0` · `own 2 b,b -> shared`.

  None is the unknown callee's line.

**What they move:**

| file | unknown calls | distinct names | entries holding `any` | entries projecting "pure" | "top" |
|---|---|---|---|---|---|
| core.vs as `vs.core`, 266 → 281 rows | 3,397 → **3,302** | 840 → 825 | 2,332 → **2,302** of 2,837 | 476 → **505** | 357 → 331 |
| macros.vs as `vs.macros` | 140 → **139** | 60 → 59 | 202 → **201** of 633 | 394 → **395** | 7 → 6 |
| reader.vs, analyzer.vs (no call of any of them) | 121, 4,349: unchanged | 72, 610 | 52, 996 | 26, 456 | 4, 69 |

- **The names, counted exactly in core.vs** (`eo-unk-count`, under the 266-row roster, then the 281-row one):
  `rt-coll-map-has?` 12, `rt-map-keys` 7, `rt-extcid-core` 6, `num-cast` 6, `num-bxor` 6, `num-bandn` 6, `rt-calln` 6,
  `rt-array-zipmap` 6, `rt-hash-zipmap` 6, `rt-coll-map-dissoc` 6, `rt-nano-time` 6, `rt-scatn` 6, `rt-persisted?` 6,
  `char-code-at-0` 5, `rt-fobj-jxt` 5: 95 → 0.
- **Against the expectation:**
  - core.vs fell by 95, exactly the point estimate (no less than 85 expected); the other names moved 0 net.
  - macros.vs fell by 1 where I said it would not move: the expectation was low by 1. I counted calls by their bare
    spelling only, and macros.vs:2097 calls `(vs.core/rt-extcid-core)` qualified. That one call is the fall (59
    distinct names from 60; the 14 names shown are unchanged).
  - reader.vs and analyzer.vs are unchanged, as expected (I re-checked their text for qualified spellings: none).
- **The coordinator's ruling on the comparison rule** (out/u3.md, 2:19 AM ET, read at 2:35 AM ET): keep the direction.
  Going the other way would not stop at the eight rows: a hash map keyed by a deftype runs the program's own `-equiv`
  and `-hash` on every `get` and `contains?`, so the core table's F1 verdicts would fall with it. The spec's step 2
  now (a) names the rule an assumption, with equality and hash beside the comparator: Clojure's contract, which the
  type system does not check; and (b) says, for unit 4, that a comparator's capabilities are charged where the fn
  value is handed to the root (`sorted-map-by`, `sorted-set-by`, `rt-sorted-by`), not at the later lookup. No row
  changed.

## 32. A fourteenth batch: 5 vs.core leaves, and what an unknown-call count counts

Source only, as §17 to §31. The spec's 2:20 AM ET amendment (`ba1742a24`) held the expected delta before the source
edit; the rows and the pins are `739c98fb3`. The names are the rest of r23's ranks 31–130 that §29–§31 had not read.

| class | names | the body read (program_runtime.vs) | the core fn it matches |
|---|---|---|---|
| 1 | `rt-str-hash32` | `tw_hash_row` (:91644): a string's hash | `hash` |
| 2 | `rt-thrown-value` | :33420: a caught marker's payload slot | a part |
| 3 | `rt-map-vals` | `map_vals` (:30473) | `vals` |
| 4 | `rt-transient-assoc` | `tr_assoc` (:30655): the transient written in place; its key lookup a comparison (§31) | `assoc!` |
| 12 | `rt-stream-ref` | :92191: a stream's slot, which `rt-stream-set!` writes in place, read as a cell | `frame-slot-offset` (a row) |

**Not rows, read:**
- `rt-store!` (:31571, `store_bump`): the store window's global counter.
- `rt-acc-cat` (`pcat`, :24007): it walks its seqable through `pitems`, which can realize a lazy seq.
- `rt-try2` (:33401): a caught call, as `rt-try0`.
- `rt-atom-cas-id!` (:31512): a CAS, as `js/kr.runtime_cas_BANG`.
- `rt-atom-meta-set!` (:31510): the atom's metadata.
- `rt-typed` (:91410): a root copied with new metadata, as `rt-root-with-meta`.

**The session check** (`session-roster286.txt`; one fresh session, 2:33:40–2:44:37 AM ET, rc 0, 657 s, no native
compile; the section exactly as in the tree, lines 7550–9837):

- effect rows 13 deftests / 211 assertions (the roster's 80), ownership 6 / 35, the cell map's 9: **255 passed, 0
  failed**, no E row. The pinned pairs read alike:
  - `rt-str-hash32` and `hash`: `effect 1 -` · `own 1 b -> scalar`;
  - `rt-map-vals` and `vals`: `effect 1 alloc` · `own 1 c -> fresh`;
  - `rt-transient-assoc` and `assoc!`: `effect 3 alloc` · `own 3 c,c,c -> reuse:0`.

**What they move:**

| file | unknown calls | distinct names | entries holding `any` | entries projecting "pure" | "top" |
|---|---|---|---|---|---|
| core.vs as `vs.core`, 281 → 286 rows | 3,302 → **3,277** | 825 → 820 | 2,302 → **2,300** of 2,837 | 505 → 505 | 331 → 327 |
| macros.vs as `vs.macros` | 139 → **137** | 59 → 58 | 201 → 201 | 395 → 395 | 6 → 6 |
| analyzer.vs as `vs.analyzer` (the scanned copy) | 4,349 → **4,348** | 610 → 609 | 996 → 996 | 456 → 456 | 69 → 69 |
| reader.vs (no call of any of them) | 121: unchanged | 72 | 52 | 26 | 4 |

- **The names, counted exactly** (`eo-unk-count`, under the 281-row roster, then the 286-row one):
  - core.vs: 5 each, 25 → 0;
  - macros.vs: `rt-str-hash32` 2 → 0;
  - analyzer.vs: `rt-str-hash32` 1 → 0.
- **Against the expectation:**
  - core.vs fell by 25, the point estimate.
  - analyzer.vs fell by 1, inside its band.
  - macros.vs fell by 2, over the band of 0 to 1 by one. The band came from a text count: one call, at
    macros.vs:2105.
  - The other names moved 0 net in every file.
- **Why one call counted 2: an unknown-call count counts walks, not call sites** (read in the source).
  - The call is inside `-leg-layout`'s `loop` (macros.vs:2098-2105). `eo-loop` (analyzer.vs:9153) walks a loop's body
    once per round, up to five, until the loop variables' values cover themselves. `sig` and `aks` change in the first
    round, so the body is walked twice, and the logger records each walk.
  - That is also why earlier text counts and measured counts differed (`rt-coll-map-dissoc`: 4 calls in the text, 6
    counted, §31). It changes no row: a row is a call's reading, and each walk reads it the same way.
  - Expectations from now on are set from a measured count of the name where one exists, and otherwise from the text,
    with the band widened for calls inside a `loop`.

**The records.** Each of the last three batches was followed by its own `bin/vs build` harvest (11:56, 12:28 and
13:06 of wall clock, 1:33 to 2:33 AM ET). The session check does not need them: it loads the section from source. Rule
22 makes the long build the last step of a unit, after every change it must carry is written. So this batch is not
harvested on its own. The records on ts/unit-3 are those of `d705d4f6e` (`e3b8b8b4d`), stale from
`739c98fb3` on. The next harvest runs once, when the roster batches end, and its records are the ones to land with the
probe pair.

## 33. A fifteenth batch: 11 vs.core leaves, and a row that shortens a loop's walk

This step changed source only, as §17 to §32 did. The spec's 2:50 AM ET amendment (`1229c1e93`) held the expected delta
before the source edit. The rows and the pins are `bbcba6be4`. The names come from r24's ranks 130–179.

| class | names | the body read (program_runtime.vs) | the core fn it matches |
|---|---|---|---|
| 1 | `list-count`, `rt-form-tag?`, `rt-form-in?` | ground row `k7cnt` (:10030); :33599–33601, a form's tag byte and count read | `count` |
| 2 | `vector-nth2` | ground row `k7nthv` (:10532) | `nth` |
| 3 | `__vs-hmValsArm`, `rt-seq-from-raw` | ground row `k7vals` → `k7_enum` (:10645), a fresh vector of the values; `seq_from_raw` (:27235), the list's tail or a fresh list of its items | `vals`, `rt-seq-from` |
| 5 | `rt-mfn-new` | :31661, a new `'mfn '` block holding its arguments | a constructor |
| 6 | `rt-kw-str`, `rt-text-subs2`, `rt-strleaf` | `kw_str` (:25750), `str_csub` (:25944), `leaf_big` (:33612): fresh strings | `name`, `subs` |
| 7 | `rt-thread-id` | :31639, the host's thread id | `rand` (host state) |

**Not rows, read:**
- `rt-read-mark` (:3561): it sets the thread's read mark.
- `rt-var-root!` and `rt-var-flags-swap!`: the var table.
- `rt-thread-base!` (:92217): the thread's base.
- `rt-sort` (:34020): its fns are arguments 2 and 3, and `eo-hof-fn-at?` reads a core fn's fn positions by its name.
- `am-dissoc-arm`: it has no body.
- `load-i32`, `u16`, `u8`: `mmap/` emitter spellings, as `i32`.
- 29 core.vs `defn`s below their first call (forward references). The spec's 2:50 AM amendment names them.

**The session check** (`session-roster297.txt`). It ran in one fresh session, 2:52:35–3:06:23 AM ET, rc 0, 828 s,
with no native compile. The section was exactly as in the tree, lines 7550–9853.

- The tests: **259 passed, 0 failed**, with no E row.
  - effect rows: 13 deftests, 215 assertions (the roster's 84);
  - ownership: 6 deftests, 35 assertions;
  - the cell map: 9.
- The pinned pairs read alike:
  - `rt-kw-str` and `name`: `effect 1 alloc` · `own 1 b -> fresh`;
  - `__vs-hmValsArm` and `vals`: `effect 1 alloc` · `own 1 c -> fresh`;
  - `vector-nth2` and `nth`: `effect 2 -` · `own 2 b,b -> alias:0.*`;
  - `rt-thread-id` and `rand`: `effect 0 io` · `own 0 - -> scalar`.

**What they move:**

| file | unknown calls | distinct names | entries holding `any` | entries projecting "pure" | "top" |
|---|---|---|---|---|---|
| core.vs as `vs.core`, 286 → 297 rows | 3,277 → **3,233** | 820 → 809 | 2,300 → **2,299** of 2,837 | 505 → 506 | 327 → 326 |
| macros.vs as `vs.macros` (no spelling of any of them) | 137: unchanged | 58 | 201 | 395 | 6 |
| analyzer.vs as `vs.analyzer` (the scanned copy; none) | 4,348: unchanged | 609 | 996 | 456 | 69 |
| reader.vs (none) | 121: unchanged | 72 | 52 | 26 | 4 |

- **Against the expectation, core.vs fell by one more than I expected: 44, where I wrote 43 exactly.**
  - The 43 named calls went, as counted (`eo-unk-count`: 4 of each and 3 of `rt-strleaf` under 286 rows; 0 under 297).
  - The 44th is `vs-equal`, a forward reference, which fell from 4 to 3. Comparing r24's and r25's per-name counts
    over the names both runs list, no other name changed.
- **Why `vs-equal` fell.**
  - `equal-seqs` (core.vs:2832) loops to its bound `ca`, which is `(seq-count a tba)`. `seq-count` (:2827) answers
    `vector-count` or `list-count`.
  - At 286 rows `list-count` was unknown, so `ca` was `any`. `(recur ca false)` widened the loop's `i`, and `eo-loop`
    walked the body a second round.
  - At 297 rows `list-count` answers a scalar. So the loop covers itself after one round, and the `vs-equal` call in
    its body (:2847) is walked once, not twice.
- So a row can lower the count of a name it does not name, by shortening a loop's fixed point. This is §32's walk
  effect, the other way round. An expectation for named calls is a floor, not an exact figure, when a call it removes
  feeds a loop's values.

## 34. A sixteenth batch: 21 vs.core leaves

This step changed source only, as §17 to §33 did. The spec's 3:09 AM ET amendment (`f70d2c2cf`) held the expected delta
before the source edit. The rows and the pins are `f6f0cbd68`. The names come from r25's ranks 150–299.

| class | names | the body read (program_runtime.vs) | the core fn it matches |
|---|---|---|---|
| 1 | `hash-map-count`, `__vs-amCount` | ground row `k7cnt` | `count` |
| 1 | `hash-map-has-arm`, `set-has-arm` | ground row `k7kp` (a comparison is a read, §31) | `contains?`, `__vs-amContains`'s row |
| 1 | `num-int`, `num-double`, `num-zero?`, `num-neg?`, `num-quot` | the `prog:vs.core/num-…/n` exports, :4322–4342 | `int`, `double`, `zero?`, `neg?`, `quot` |
| 1 | `rt-class-block-size`, `rt-xnum?`, `rt-ratio?`, `rt-bigdec?`, `rt-vecform?`, `rt-state-acc-has?`, `rt-xf-argn` | a fixed table, a number's kind, a builder test and length, a field boxed | `rt-acc?`, `rt-text-count` |
| 1 | `rt-kw-of`, `rt-kw-find` | :30049–30056, the canonical keyword of a text, made or found | `keyword` (class 1 in the core table) |
| 6 | `rt-text-subs3` | `str_csub` | `subs` |
| 7 | `num-rand` | :4727 | `rand` |
| 12 | `rt-stream-kind` | :92190, the word at offset 24, which is `rt-stream-ref`'s slot 0 | a cell read |

**Not rows, read.** The spec's 3:09 AM amendment lists them with reasons. The three to note:
- `rt-get-door` (:95562): its third argument can be the answer, and class 2 joins a default only for the names
  `eo-class-call` lists. Making it a row is an edit of `eo-class-call`, not of the roster.
- `rt-seal-eq` and `rt-str-all`: I have not read their bodies through.

**The session check** (`session-roster318.txt`). It ran in one fresh session, 3:10:43–3:31:38 AM ET, rc 0, 1,255 s,
with no native compile. The section was exactly as in the tree, lines 7550–9870.
- The wall clock was 427 s longer than r25's 828 s for the same request shape, and no other job of mine was running. I
  don't know why.
- The tests: **263 passed, 0 failed**, with no E row.
  - effect rows: 13 deftests, 219 assertions (the roster's 88);
  - ownership: 6 deftests, 35 assertions;
  - the cell map: 9.
- The pinned pairs read alike:
  - `hash-map-count` and `count`: `effect 1 -` · `own 1 b -> scalar`;
  - `num-quot` and `quot`: `effect 2 -` · `own 2 b,b -> scalar`;
  - `rt-kw-of` and `keyword`: `effect 1 -` · `own 1 b -> scalar`;
  - `num-rand` and `rand`: `effect 0 io` · `own 0 - -> scalar`.

**What they move:**

| file | unknown calls | distinct names | entries holding `any` | entries projecting "pure" | "top" |
|---|---|---|---|---|---|
| core.vs as `vs.core`, 297 → 318 rows | 3,233 → **3,179** | 809 → 788 | 2,299 → **2,281** of 2,837 | 506 → 521 | 326 → 315 |
| reader.vs as `vs.reader` | 121 → **119** | 72 → 70 | 52 → 52 | 26 → 26 | 4 → 4 |
| macros.vs as `vs.macros` (no spelling of any of them) | 137: unchanged | 58 | 201 | 395 | 6 |
| analyzer.vs as `vs.analyzer` (the scanned copy; none) | 4,348: unchanged | 609 | 996 | 456 | 69 |

- **Against the expectation:** every file moved as expected.
  - core.vs fell by 54, the floor, and no other name moved.
  - reader.vs fell by 2, its two `ratio-integral` calls.
  - macros.vs and analyzer.vs did not move.
- This batch moved `any` the most of any batch since §28 (18 entries). Its rows are scalar reads that many core fns
  call directly.

## 35. A seventeenth batch: 23 vs.core leaves, and `rt-get-door`'s default

This step changed source and one class rule. The spec's 3:34 AM ET amendment (`de4f93917`) held the expected delta
before the source edit. The rows, the rule and the pins are `76224e0e8`. The names come from r26's ranks 270–419.

| class | names | the body read (program_runtime.vs) | the core fn it matches |
|---|---|---|---|
| 1 | `num-equiv`, `num-ushr`, `num-rem` | the `prog:vs.core/num-…/2` exports (:4388, :4704, :4323) | `==`, `unsigned-bit-shift-right`, `rem` |
| 1 | `set-count`, `vector-has-index-arm` | ground rows `k7cnt`, `k7vhi` | `count`, an index test |
| 1 | `rt-struct-index`, `rt-type-word`, `rt-mnum?`, `rt-bin-ubyte` | :91464, :91641, :3569, :94767 (no row writes a binary in place) | — |
| 1 | `rt-extcid-version`, `-inner-off`, `-version-off`, `-flags-off`, `-f-active` | :33347–33353, constants | — |
| 2 | `rt-root-meta` | :91391, the root's metadata | a part |
| 2 | `rt-get-door` | :95562, the third argument answered on a miss | `get` with a default |
| 3 | `__vs-amValsArm`, `rt-zipmap` | ground row `k7vals`; :30469 | `vals`, `zipmap` |
| 4 | `rt-transient-dissoc` | :30711 | `dissoc!` |
| 6 | `rt-xnum-pr`, `rt-mnum-pr`, `rt-ch-pr`, `rt-re-pattern` | fresh text; `ch_rd` (:25880) makes a fresh literal | `str`, `re-pattern` |

**The class rule.** `eo-class-call`'s class 2 joins argument 3 as a possible answer for `get`, `nth`, `get-in`,
`vector-nth-arm`, `rt-hm-get3` and `hash-map-get-arm`. It now does so for `rt-get-door` too. Without the join the row
would say the answer is only a part of the map, and a miss answers the default.

**Not rows, read.** The spec's 3:34 AM amendment lists them with reasons. Three matter here:
- `rt-map-find` answers a fresh entry that can hold its key argument. Core `find` reads class 2 with the step `?`, by
  its name, so the leaf would not read as `find`. Which reading is right is not settled.
- `rt-acc-pop!` writes the builder in place and answers a slot. No class says both.
- `rt-hash-unordered` goes through `pitems`, which can realize a lazy seq.

**The session check** (`session-roster341.txt`). It ran in one fresh session, 3:35:41–4:02:55 AM ET, rc 0, 1,634 s,
with no native compile. The section was exactly as in the tree, lines 7550–9888.
- The wall clock was the longest of these checks (r25 828 s, r26 1,255 s). The four scans took 36–77 s each, as
  before. I don't know where the rest of the time went.
- The tests: **267 passed, 0 failed**, with no E row.
  - effect rows: 13 deftests, 223 assertions (the roster's 92);
  - ownership: 6 deftests, 35 assertions;
  - the cell map: 9.
- The pinned pairs read alike:
  - `rt-get-door` and `get` with a default: `effect 3 -` · `own 3 b,b,c -> shared`;
  - `num-rem` and `rem`: `effect 2 -` · `own 2 b,b -> scalar`;
  - `rt-zipmap` and `zipmap`: `effect 2 alloc` · `own 2 c,c -> fresh`;
  - `rt-transient-dissoc` and `dissoc!`: `effect 2 alloc` · `own 2 c,c -> reuse:0`.

**What they move:**

| file | unknown calls | distinct names | entries holding `any` | entries projecting "pure" | "top" |
|---|---|---|---|---|---|
| core.vs as `vs.core`, 318 → 341 rows | 3,179 → **3,145** | 788 → 765 | 2,281 → **2,270** of 2,837 | 521 → 532 | 315 → 311 |
| macros.vs as `vs.macros` | 137 → **136** | 58 → 57 | 201 → 201 | 395 → 395 | 6 → 6 |
| analyzer.vs as `vs.analyzer` (the scanned copy) | 4,348 → **4,347** | 609 → 608 | 996 → 996 | 456 → 456 | 69 → 69 |
| reader.vs (none) | 119: unchanged | 70 | 52 | 26 | 4 |

- **Against the expectation:** every file moved as expected.
  - core.vs fell by 34, the floor (the 34 named calls, including `rt-get-door`'s 2), and no other name moved.
  - macros.vs and analyzer.vs fell by 1 each.
- **What the roster still leaves.**
  - After seventeen batches, core.vs's 3,145 unknown calls are mostly the not-rows of step 2 (the 30 most-read names
    alone are 1,376 of them, r27).
  - The names past rank 270 are called once or twice each. A batch of about 25 rows now moves about 30 calls, and its
    check takes 14 to 27 minutes here.

## 36. An eighteenth batch: 12 vs.core leaves, a pin that failed, and a slower instrument

This step changed source and one class rule. The spec's 4:04 AM ET amendment (`758f9af05`) held the expected delta
before the source edit. The rows, the rule and the pins are `ea396dc1b`. The names come from r27's ranks 395–544.

**The check failed one pin.** `rt-fobj-cst` does not read as `constantly`:
- `(defn fc [x] (vs.core/rt-fobj-cst x))` reads `effect 1 alloc latent=0` · `own 1 c -> fresh`;
- `(defn fc0 [x] (constantly x))` reads `effect 1 alloc` · `own 1 s -> fresh`.

The cause, read in the source:
- The row is class 11, a built fn, so `eo-class-call` hands the call to `eo-hof-call` (analyzer.vs:9098).
- `eo-hof-call` asks `eo-hof-fn-at?` (:8972) which arguments are fns it calls. That table names `constantly` (none)
  but not `vs.core/rt-fobj-cst`. Its `:else` takes argument 1 as a fn.
- So the leaf charged `x` as a fn called later (`latent=0`) and consumed (`c`), where `constantly` stores it (`s`)
  and never calls it.

The row's class is right; the table is wrong. The leaf is the only class 9 or 11 row in the roster, and core.vs calls
it once, in `prog--constantly--1` (core.vs:9376). The fix names it beside `constantly`. It is §37's, checked with the
last batch.

| class | names | the body read (program_runtime.vs) | the core fn it matches |
|---|---|---|---|
| 1 | `host-type-of`, `rt-int-key?`, `rt-ktag`, `num-pos?`, `num-float`, `rt-range-n`, `rt-compare`, `rt-acc-empty?`, `rt-parse-dbl` | ground row `k7typeof` for `host-type-of`; the rest scalars from reads; `rt-compare` is a comparison, a read (§31) | `pos?`, `compare`, `parse-double` |
| 2 | `__vs-setGetArm`, `rt-sorted-cmp` | ground row `k7hmget` at three operands, the third argument answered on a miss; the sorted root's comparator | `get` with a default; a part |
| 11 | `rt-fobj-cst` | a built fn holding its argument | `constantly` |

**The class rule.** `eo-class-call`'s class 2 joins argument 3 for `__vs-setGetArm` too, as §35 did for
`rt-get-door`.

**The instrument.** The first run of this check stopped at the 30-minute limit of a background task. It started at
4:06:08 AM ET, and its last answer, R 251, was inside the slices.
- The cause, read in the scratch source: `eo7.vs`'s `eo-unk-slice` counted the unknown list again on every call. It
  then ran a selection sort from rank 0, with a linear search of the ranks already taken at each step. So a slice at
  rank r cost about r² steps, and every slice paid it again.
- The checks had been slowing with the rank they read: r25 828 s, r26 1,255 s, r27 1,634 s.
- `eo8.vs` counts and orders the list once per scan and memoizes it. It uses a counting sort by count, descending,
  with ties first seen first, which is `eo7.vs`'s order. Each slice reads its ranks from that order.
- The re-run took **466 s**. That is the fix's measure, and the cause's confirmation.

**The session check** (`session-roster353.txt`). It ran in one fresh session, 4:37:17–4:45:03 AM ET, rc 0, 466 s,
with no native compile. The section was exactly as in the tree, lines 7550–9900.
- The tests: **270 passed, 1 failed**, with no E row.
  - effect rows: 13 deftests, 226 passed and 1 failed (the roster's 95 and 1);
  - ownership: 6 deftests, 35 assertions;
  - the cell map: 9.
- The other pinned pairs read alike:
  - `rt-compare` and `compare`: `effect 2 -` · `own 2 b,b -> scalar`;
  - `__vs-setGetArm` and `get` with a default: `effect 3 -` · `own 3 b,b,c -> shared`;
  - `num-pos?` and `pos?`: `effect 1 -` · `own 1 b -> scalar`.

**What they move:**

| file | unknown calls | distinct names | entries holding `any` | entries projecting "pure" | "top" |
|---|---|---|---|---|---|
| core.vs as `vs.core`, 341 → 353 rows | 3,145 → **3,133** | 765 → 753 | 2,270 → **2,266** of 2,837 | 532 → 535 | 311 → 307 |
| macros.vs as `vs.macros` | 136: unchanged | 57 | 201 | 395 | 6 |
| analyzer.vs as `vs.analyzer` (the scanned copy) | 4,347: unchanged | 608 | 996 | 456 | 69 |
| reader.vs (none) | 119: unchanged | 70 | 52 | 26 | 4 |

- **Against the expectation:** core.vs fell by 12, the floor (the 12 named calls), and no other name moved. The other
  files have no call to the batch's names, as expected.
- **The roster's end.** The slices ran from rank 520 to the end of the list, rank 752. One batch is left, from them.

## 37. The nineteenth batch, the roster's last: 25 vs.core leaves, and a fix that did not reach core.vs

This step changed source and one table. The spec's 4:50 AM ET amendment (`57998df48`) held the expected delta before
the source edit. The rows, the fix and the pins are `7c9b846ac`. The names come from r28's ranks 520–752, the end of
its list.

| class | names | the body read (program_runtime.vs) | the core fn it matches |
|---|---|---|---|
| 1 | `num-bigint`, `num-byte`, `num-ubyte`, `num-ushort`, `num-uint`, `num-ulong`, `num-numerator`, `num-denominator`, `num-mod` | the `prog:vs.core/num-…` exports (:4324–4348) | `bigint`, `mod` |
| 1 | `rt-litkind`, `rt-f32`, `rt-kwblk?`, `rt-form?`, `rt-stream?`, `rt-mix-coll-hash`, `rt-hash-combine`, `rt-extcid-sha-off`, `rt-xlit` | :3500, :25317, :33594, :33598, :92189, :91902, :91904, :33351, :3064 | — |
| 1 | `rt-sorted-compare`, `rt-sorted-seek` | :91926, :91931, the root's comparator: a comparison is a read (§31) | — |
| 1 | `rt-kw-text`, `rt-pint` | :33597, :33627 | `keyword`, `parse-long` |
| 2 | `rt-bigf-bign` | :3510, a load from its argument | a part |
| 6 | `rt-bin-str`, `rt-rgxl` | :94760, :33625, new text | `str`, `re-pattern` |

**The session check** (`session-roster378.txt`). It ran in one fresh session, 4:53:04–5:01:51 AM ET, rc 0, 527 s,
with no native compile. The section was exactly as in the tree, lines 7550–9917.
- The tests: **274 passed, 0 failed**, with no E row, as expected.
  - effect rows: 13 deftests, 230 assertions (the roster's 99);
  - ownership: 6 deftests, 35 assertions;
  - the cell map: 9.
- The pinned pairs read alike, r28's failure included:
  - `rt-fobj-cst` and `constantly`: `effect 1 alloc` · `own 1 s -> fresh`;
  - `num-mod` and `mod`: `effect 2 -` · `own 2 b,b -> scalar`;
  - `rt-pint` and `parse-long`, `rt-kw-text` and `keyword`: `effect 1 -` · `own 1 b -> scalar`.

**What they move:**

| file | unknown calls | distinct names | entries holding `any` | entries projecting "pure" | "top" |
|---|---|---|---|---|---|
| core.vs as `vs.core`, 353 → 378 rows | 3,133 → **3,108** | 753 → 728 | 2,266 → **2,259** of 2,837 | 535 → 541 | 307 → 301 |
| macros.vs as `vs.macros` | 136 → **135** | 57 → 56 | 201 → **194** | 395 → 402 | 6 → 5 |
| analyzer.vs as `vs.analyzer` (the scanned copy) | 4,347 → **4,344** | 608 → 606 | 996 → 996 | 456 → 456 | 69 → 68 |
| reader.vs as `vs.reader` | 119 → **118** | 70 → 69 | 52 → 52 | 26 → 26 | 4 → 4 |

- **Against the expectation:** every file fell by exactly its floor: core.vs by 25, macros.vs by 1, analyzer.vs by 3,
  reader.vs by 1.
  - macros.vs's one call (`vs.core/rt-litkind` in `f6-long-lit`) took 7 entries out of `any` and made 7 more
    project "pure". I read that as the row reaching `f6-long-lit`'s callers too; I did not list the 7 entries.

**The fix did not reach core.vs.** After each core.vs scan the check printed `vs.core/prog--constantly--1`'s summary
(core.vs:9376, `(rt-fobj-cst x)`). Under both rosters it reads `effect 1 alloc latent=0` · `own 1 c -> fresh`, r28's
wrong reading. The first scan, under the 353-row roster with the fixed table, also has r28's counts exactly (`any`
2,266, "pure" 535, "top" 307).

The cause, read in the source:
- core.vs calls its leaves by bare name. A bare name with no definition reads as `clojure.core/…` (`f1-qname`), so
  the call goes to `eo-core-call` with the bare name.
- `eo-core-call` takes the class from `eo-bare-class`, which falls back to this namespace's spelling
  (`vs.core/rt-fobj-cst`, class 11). But it hands `eo-class-call` the bare name, `rt-fobj-cst`.
- `eo-hof-fn-at?` names the qualified spelling, so the bare name falls to its `:else`.
- The pin passed because `fc` spells the leaf `vs.core/rt-fobj-cst`.

The same gap hides a second defect, found by reading `eo-class-call`'s other name tests:
- The class-2 join of a default argument names five qualified spellings: `vector-nth-arm`, `rt-hm-get3`,
  `hash-map-get-arm`, `rt-get-door` and `__vs-setGetArm`.
- core.vs calls all five bare: 10, 12, 6, 2 and 1 call sites, by grep (not all of them with three operands).
- So no core.vs call of them has had the join: a miss's default is not among the answers its caller's row says.
- No other name test in `eo-class-call`, `eo-hof-call`, `eo-hof-fn-at?` or `eo-hof-kind` names a leaf. The rest
  (`get`, `nth`, `get-in`, `find`, `ex-data`, `ex-message`, `trampoline`) are core fns, which never take this path.

The fix is at the producer: `eo-core-call` hands on the spelling it read the class from. It is §38's, with its pins
and its expected delta written in the spec first.

## 38. A bare leaf is read by the spelling its row has

This step changed source and no row. The spec's 5:04 AM ET amendment (`d82f6b579`) held the expected delta before the
source edit. The fix and its two pins are `072b08a58`.

**The fix.** `eo-core-call` used to read a bare leaf's class from this namespace's spelling (`eo-bare-class`) and then
hand `eo-class-call` the bare name.
- A new `eo-bare-name` answers the spelling the class is read from. That is the bare name when it has a row (or when
  nothing has one), and this namespace's spelling when only that one has a row.
- `eo-core-call` hands that spelling on. `eo-bare-class` is now the class of `eo-bare-name`, the same value as before.
- So the leaf names in `eo-hof-fn-at?` and in class 2's join of a default (all qualified, §37) now hold for core.vs's
  bare calls.

**The pins**, in `a-bare-core-leaf-reads-vs-cores-row`, noted in `vs.core` as its first one is:
- a bare `rt-fobj-cst` reads as `constantly`: `effect 1 alloc` · `own 1 s -> fresh`;
- a bare `rt-get-door` with a default reads as `get` with one: `effect 3 -` · `own 3 b,b,c -> shared`.

**The session check** (`session-roster378-bare.txt`). It ran in one fresh session, 5:06:19–5:13:31 AM ET, rc 0,
431 s, with no native compile. The section was exactly as in the tree, lines 7550–9926.
- core.vs was scanned twice. The first scan used the fix. The second used r29's `eo-core-call`, redefined in the
  session. The fix was then redefined back before the tests.
- The tests: **276 passed, 0 failed**, with no E row, as expected.
  - effect rows: 13 deftests, 232 assertions (the roster's 99; the bare-leaf deftest's 5);
  - ownership: 6 deftests, 35 assertions;
  - the cell map: 9.

| core.vs as `vs.core`, 378 rows | unknown calls | `any` | "pure" | "top" | `prog--constantly--1` |
|---|---|---|---|---|---|
| r29's `eo-core-call` (R 251–253) | 3,108 | 2,259 | 541 | 301 | `effect 1 alloc latent=0` · `own 1 c -> fresh` |
| the fix (R 247–249) | 3,108 | 2,259 | **542** | 301 | `effect 1 alloc` · `own 1 s -> fresh` |

- The old function reproduces r29's numbers exactly, so the difference is the fix's.
- "Pure" rose by 1, and nothing else moved. I did not list which entry changed.
- The default join's effect is not visible in the three entries printed. `prog--get--3`, `-c2-get3` and
  `prog--get--2` read `any` (`own … s -> shared`) both ways, because each also calls names with no row
  (`prog-h-iface-method`, `rt-call2`). What the join changes on a bare call is shown by the `rt-get-door` pin.
- macros.vs (135, `any` 194, "pure" 402), analyzer.vs (4,344) and reader.vs (118) read as r29 measured them, as
  expected: none of them calls the six leaves bare.

**Where the roster ends.**
- The roster has 378 rows. Its last batch read r28's list to its end (§37).
- core.vs's 3,108 remaining unknown calls are the not-rows of step 2:
  - forward references;
  - the tally's and the allocator's own ops;
  - the var and namespace tables, the binding stack, global cells;
  - program code (`pitems`, `pr-str`), traps, caught calls, CAS;
  - interop and host stubs;
  - leaves that write an argument in place in a way no class describes.
- The 30 most-read names are 1,376 of them (r30, R 248: the sum of its 30 counts).

## 39. The post-roster harvest

The roster is complete at 378 rows (§37), and the bare-spelling fix is checked (§38). This is the one harvest §32
named, run when the roster batches ended.

**The change list**, written before the build (rule 22). These are the analyzer.vs forms edited since the last
records (`e3b8b8b4d`, at `d705d4f6e`), each checked by a session run, r24–r30:
- `eo-intrinsic-class` (batches 14–19);
- `eo-class-call` (the default join's two added names);
- `eo-hof-fn-at?` (`rt-fobj-cst`);
- `eo-core-call`, `eo-bare-class` and the new `eo-bare-name` (§38).

Nothing else was pending.

**The build.** `bin/vs build` ran alone, in the background, with a log, 5:15:06–5:30:32 AM ET (15:26 of wall
clock), rc 0, on tree `9d583b32c`.
- `VS-BUILD stale set: 6 records in 1 files` (src/vs/analyzer.vs);
- `HARVEST: src/vs/analyzer.vs · minter 95a011effe3a3f6b · stale 0`;
- `VS-BUILD RECORDS-CHECK: definitions 19647 · stale 0 · doubled 0 · layout value 13792 c`.

There is one definition more than at `e3b8b8b4d` (19,646): `eo-bare-name`. Seven `fn.wasm` changed: the six forms
above, and `eo-call`. The other changed records under `records/vs.analyzer/` are stamps of callers built against the
edited forms (`eo-call-unk`, `eo-hof-call`, `eo-list`, `eo-update-call`, `eo-user-call`).

**The records to land with unit 3's probe pair** are `6fc9adf12` on ts/unit-3. They replace `e3b8b8b4d`.

## 40. The section as compiler member code: unit 5's eo-vset, and the two maps

**Why.** The coordinator's 6:39 AM ET note (out/u3.md) reports what unit 5's pair found:
- The section runs as compiler member code in unit 5's pair, the first linked compiler to run it (unit 5's planner
  calls `eo-form-in-env`, `own-of` and `param-use` inside the builder).
- There an `assoc` onto a vector or onto a hash map traps. core.vs's `-c2-assoc3` (core.vs:3456) takes its own arm
  only for an array map (type byte 22). Anything else evaluates `(js/Array.)`, the unarmed `host.construct-0`.
- Unit 5 measured the vector case on its probe-only pair `f7bd4353f8022b45` (U5 §8). The map case is the note's.

**The changes.** The spec's 6:54 AM ET amendment (`99c7e2ba4`) held the expected delta before the source edit.
- **`8c3511e49`.** Unit 5's `0aa0a5327`, taken with `cherry-pick -x`. The analyzer.vs change is byte for byte the
  same (diffed). `eo-vset` rebuilds a vector with `conj`, and the section's thirteen assocs onto vectors call it.
  - The commit's U5 doc hunk (§8) did not apply, because U5's earlier sections are not on this branch. This branch's
    copy of the file is kept, so the file comes only from unit 5's branch.
- **`f76dce1f3`.** `eo-infer-source` (one entry for each definition) and `eo-binding-classes` (one for each binding)
  build their maps from `{}` with `vs.core/rt-passoc`, not `assoc`.
  - That is the kernel's map assoc (`$passoc`, program_runtime.vs:25407): an array or hash map, the key minted
    canonical. core.vs's own map writes use it.
  - A new pin in `binding-classes`: ten `let` bindings give ten classes, past the eight an array map holds.
- **Not changed:** the `(hash-set)` of `eo-labels-set`, `eo-cells-set` and `eo-latent-set`. The note fixes
  `(hash-set)` and `(vector)` at their producer in core.vs, in the re-stamp landing.

**The session check** (`session-member-maps.txt`). It ran in one fresh session, 6:55:31–7:03:33 AM ET, rc 0, 482 s.
- The tests: **277 passed, 0 failed**, as expected:
  - effect rows: 232;
  - ownership: 36, `binding-classes` 10 with the new pin;
  - the cell map: 9.
- Every scan reads as r30, as expected:
  - core.vs 3,108 unknown calls, `any` 2,259, "pure" 542, "top" 301;
  - macros.vs 135;
  - analyzer.vs 4,344;
  - reader.vs 118.
- The four core.vs summaries R 250 prints are r30's R 249, character for character.
- The dev image runs the section as session code, where neither assoc traps. So this check shows only that the
  change changes no answer. Whether the traps are gone as member code is measured only in a linked pair: it is on
  the probe pair's change list.

## 41. The harvest after the member-code changes

**The change list**, written before the build (rule 22). These are the analyzer.vs forms changed since the records
of `6fc9adf12`, each checked in r31 (§40):
- `8c3511e49`: the new `eo-vset` and the thirteen vector assocs that call it;
- `f76dce1f3`: `eo-infer-source` and `eo-binding-classes`.

Nothing else was pending.

**The build.** `bin/vs build` ran alone, in the background, with a log, 7:04:27–7:19:01 AM ET (14:34 of wall clock),
rc 0, on tree `ea0c04b67`.
- `VS-BUILD stale set: 15 records in 1 files` (src/vs/analyzer.vs);
- `HARVEST: src/vs/analyzer.vs · minter 95a011effe3a3f6b · stale 0`;
- `VS-BUILD RECORDS-CHECK: definitions 19648 · stale 0 · doubled 0 · layout value 13793 c`.

There is one definition more than at `6fc9adf12` (19,647): `eo-vset`. 23 `fn.wasm` changed: 22 rebuilt and
`eo-vset`'s new one. The rest of the changed records under `records/vs.analyzer/` are callers' stamps.

**The records to land with unit 3's probe pair** are `20dd5200c` on ts/unit-3. They replace `6fc9adf12`.

## 42. Probe pair 3, over the base: two reds and their producers

**The pair.** `bin/vs build --link /var/tmp/u3/work3` ran alone, in the background, with a log, 11:11:32 AM–12:11:00 PM
ET 2026-12-14, rc 0, on ts/unit-3 `f8ea299d286`. That tree is the merge of the base `9fdefce30cc` (C, 10:57 AM ET) plus
the 11:09 AM ET amendment's two fixes (step 8's vreset! clause, step 9's ESC guard).
- The stale set was 873 records in 12 files. Kernel boot read 507/507 and program_runtime 3257/3257 KERNEL-ENCODE-PARITY
  equal.
- `VS-BUILD RECORDS-CHECK: definitions 23222 · stale 0 · doubled 0 · layout value 17231 c` (11:55:00 AM ET).
- It linked `byform.wasm` `0d074b4530809dab`, 24,155,268 B.

**On the pair** (`VS_TEST_DIR=test/xfail/type-system/u3 VALUESCRIPT_PATH=<pair> bin/vs test -v <file>`):
u3_effect_rows 244/0 PASS and u3_in_place 14/0 PASS. u3_ownership and u3_cell_map read `FAIL(rc 72)`.

**Red 1, the base's bound edge.** Each of the two test modules is invalid wasm. The engine's ModC log reads `type
mismatch: instruction requires [i32] but stack has [i64]`. `wasm-validate --enable-all` (wabt 1.0.39) reads `type
mismatch in call, expected [i32, i32] but got [i32, i64]` at a call to `vs.core/num-lt/2`.
- The smallest repro is `(defn f [n] (let [g (fn [] 1)] (dotimes [i n] (println i)) (g)))`. Without the fn literal it is
  valid. With `(long n)` as the bound it is valid.
- The module is byte-identical (md5 `a33e85a5…`) with `VS_OWN=0`, `VS_OWN=0 VS_ZH=0`, `… VS_F5=0` and `VS_TYPES=0`.
  `VS_OWN_TRACE` and `VS_ESC_TRACE` show the switches reach the guest.
- `VS_RUNG=why` reads `LB-ON fn/1 slot=2`, then `SCOPE-OPEN fn/1 loop first-impure=call:vs.core/num-lt` twice.
- The disassembly of `rep.d/f`: the long copy boxes `i` from its i64 local, then passes `local.get 16`, the T1 carry,
  raw to `num-lt`.
- The producer is `w5-lb-env`. It appended b's 0xF2 with `w5-env-put`, but `w5-env-get` answers the first match, and
  `w5-lb-cmp-local` picks only a b already in the env as host (0xF0). So the long copy never saw b as a long, while
  `w5-t1-remap-on` read b's local from the carry. It is fixed by `w5-env-set` (amendment 12:30 PM ET; U2 §5.1 notes it).

**Red 2, step 8's own.** With `VS_T1=0` (no T1 carry, so no bound edge) the same pair reads ownership 47/0 and cell_map
50/6. The cell_map module, compiled by `bin/vs compile` and run by `vs-aot`, names the six:
- q-vol (9,865 allocations) and q-cellmap (9,651) fail `< 100`. `VS_T1=0` also boxes their accumulator; both passed on
  `98f2144d`.
- the-modi-shape-leaves-the-heap: modi-shape 93,515 allocations against captured's 87,608, as on `98f2144d`.
- The three shared-state-keeps-its-cells assertions compare against that count.

a-redefined-helper-runs-as-written passes, so step 9's guard holds. The modi source under `VS_OWN_TRACE` reads
"constructor seen in modi-shape" and no owned-cell line. The producer is `eo-oc-parts`, through `f6-row-defn-parts`,
which takes only a one-form defn body. `push*`'s two forms made its parts nil, and the check refused every key before
the vreset! clause was reached. It is fixed by `eo-defn-parts` (amendment 12:34 PM ET).

## 43. Probe pair 4: the bound edge green, modi's real refusal, and two base defects

Pair 4 is `c4419bcbe4001629` (23,729,672 B), built 12:49:16 to 1:13:48 PM ET from tree `7be88e29f`: `8fffc788f44` plus
the base `4a1a7c12c1e`, whose merge left the tree unchanged. VS-BUILD stale set: 5 records in 2 files. RECORDS-CHECK:
definitions 23224 · stale 0 · doubled 0. Its records are commit `e4a44d79e`.

- **The bound edge.** Every repro validates: c, d, e, f, g, a (`wasm-validate --enable-all`, rc 0). For d, VS_RUNG=why
  reads LB-ON slot=2, then SCOPE-OPEN println in the bound copy and num-lt in the boxed copy. The pin
  `u2_bound_edge_fn_frame_test` is 9/0.
- **Tests on pair 4.**

  | file | result |
  | --- | --- |
  | effect_rows | 244/0 |
  | ownership | 47/0 |
  | in_place | 14/0 |
  | cell_map | 50/6 |
  | escape_analysis_test | 83/8 (it passes on the shipped pair) |
  | u2_loop_bound_test (xfail) | 5/3 |
  | u3_rows.vs | slab out of memory |

  cell_map's six are the same numbers as pair 3 under `VS_T1=0`: modi-shape 93,515 against captured 87,608, q-vol
  9,865, q-cellmap 9,651, and three `(> n n0)`.
- **The base's coarse fallback.** A 3-line program reads `E 874 13614 33687841 0` at 16,618,095 B. On the shipped pair
  it reads `E 8486 320707 0 0` at 2,198,489 B. Fields 3 and 4 must read 0: that is the coordinator's check. The walk's path in p.err runs
  `O 4169 p0 → … apply-value-1 → … clo-invoke1 → invoke/d1 → prog:vs.core/rt-var-of-fn → … → clo0 → clo-new`.
  That named rt-var-of-fn. U1's ty-redef-name held a bare `"vs.core/rt-var-of-fn"` (e93d6aa92), which the coordinator
  confirmed at 1:36 PM ET and cut in the base (697bfb3208f).
- **modi's refusal.** The probe program is `/var/tmp/u3/probe/pr.vs` on pair 4. It runs the modi source through
  `eo-source-run!` and `agg-note-def!` per defn, then calls `eo-oc-check` on each piece and reads `eo-oc-bad`:

  | piece | refused |
  | --- | --- |
  | `(ssize F)` | none |
  | `(grew F)` | `*` |
  | `(push* F c)` | `*` |
  | `(spop F)` | none |
  | `(emit F c)` | none |
  | `(step F k)` | `*` |
  | the loop | `*` |
  | the final vector | none |

  Every helper is borrowed at 0 and its parts read. The refusal is grew's `(> (ssize F) @(:depth F))`: `>` is a
  builtin macro name, and a two-operand compare is no expansion (`builtin-macro-form?`). Fixed in `8e0123146`
  (amendment 1:45 PM ET).
- **A boxing defect.** It is outside U3's switches. q-plain is `(loop [i 0 v 0] (if (< i n) (recur (inc i) (+ v i)) v))`;
  the table counts its allocations for n = 10,000:

  | pair and switches | q-plain allocations |
  | --- | --- |
  | pair 4 | 9,647 |
  | pair 4, `VS_OWN=0` | 9,647 |
  | pair 4, `VS_TYPES=0` | 9,647 |
  | pair 4, `VS_T1=0` | 9,647 |
  | pair 4, all of VS_TYPES, VS_OWN, VS_ZH, VS_F5 and VS_T1 off | 9,642 |
  | pair 3 (before the `w5-env-set` fix), 1:47 PM ET | 9,647, and the same E row `E 874 13614 33687841 0` |
  | the shipped pair `4be8653ef7c` | 9 |

  Pair 3 rules out the bound-edge fix as the cause: the boxing came in with the fallback, not with `0d0df8a48`.

  Pair 4's q-plain is one function with no i64 op. Each iteration it calls num-lt/2, num-inc/1, num-add/2,
  runtime.box-i32 and r.so / r.sc / r.cy, and VS_RUNG=why prints no line for it. The shipped pair has two q-plain
  functions, each an i64 loop. This is re-derived on pair 5, which has no fallback.
- **A phantom, banked.** The first base pair (1:37 to 1:41 PM ET) ran a symlinked launcher, which set VSROOT to the
  ts/unit-3 checkout, so it was building that tree. It was stopped, and nothing was written. Its records count matched
  ts/unit-3's (23224), which gave it away.

## 44. Probe pair 5: the walk precise, modi and the boxing unmoved

2026-12-14, 1:46–2:14 PM ET. Tree `c9c9ddf6c7c`: `8e0123146` (THE OWNED CELL reads a two-operand compare as a call;
U3's four fn-maker name cuts) and the base `697bfb3208f` (C's cuts of rt-var-of-fn, rt-drop-own and rt-var-root).
Builder `539ea10656b49b46`, 23,730,143 B, linked 2:04:41 PM ET. Its stale set was 5 records in `analyzer.vs`, and
RECORDS-CHECK read definitions 23224, stale 0, doubled 0.

- **The 3-line check passes.** `(defn f [x] (+ x 1))` and a main printing `(f 41)` compile to `E 10539 408162 0 0`:
  fields 3 and 4 read 0, so the core walk is precise. The program is 4,060,518 B. The shipped pair gives
  `E 8486 320707 0 0` and 2,198,489 B.
- **The unit's files and the pins** (`VS_TEST_DIR=<dir> VALUESCRIPT_PATH=/var/tmp/u3/work5/link/byform.wasm bin/vs test -v <name>`):

  | file | pair 5 | pair 4 |
  | --- | --- | --- |
  | u3_effect_rows_test | 244/0 PASS | 244/0 PASS |
  | u3_ownership_test | 47/0 PASS | 47/0 PASS |
  | u3_in_place_test | 14/0 PASS | 14/0 PASS |
  | u3_cell_map_test | 50/6 FAIL | 50/6 FAIL |
  | u2_bound_edge_fn_frame_test | 9/0 PASS | 9/0 PASS |
  | escape_analysis_test | 83/8 FAIL | 83/8 FAIL |
  | u2_loop_bound_test | 5/3 FAIL | 5/3 FAIL |
  | u3_rows.vs | slab OOM | slab OOM |

  cell_map's six, run directly, are the same numbers as pair 4: modi-shape 93,515 allocations (87,608 captured), q-vol
  9,865, q-cellmap 9,651, and three `(> n n0)`.
- **The boxing is not the fallback.** q-plain still allocates 9,647 per 10,000 iterations (q-vol 15,773) with the
  walk precise. §43's reading, that it came with the fallback, is withdrawn.
- **modi: my fix works in the analyzer, but the compile still refuses.** A program that calls the analyzer on pair 5
  (`/var/tmp/u3/probe5/pr.vs`, with `agg-note-def!` per form) shows every helper's check clean:
  - grew, push*, step and the loop read `[]`; on pair 4 they read `[*]`.
  - `eo-oc-let` answers owned.
  - `eo-walk-top` rewrites modi-shape with `ssize__own0_sk_code` and `step__own0_sk_code`.

  So `8e0123146` fixed a real refusal. But the compile of `m.vs` (`VS_OWN_TRACE=1`) still prints "constructor seen in
  modi-shape" and no "owned cell": `eo-oc-let` runs there and refuses.
  - It is not F5 or KSR: `VS_F5=0`, `VS_KSR=0` and both give the same trace.
  - The probe cannot replay the compile's own entry, because a program cannot build the analyzer's `allowUnresolved`
    options (`src/vs/repl/session.vs` 662).
  - The 1:45 PM ET expected delta (an owned cell; cell_map 54/2) missed a second time.
  - ESC's trace on the same compile reads `inline push*: cap none … entry none`. That is ESC's own cap rule (no cap,
    no entry), not U3's check.
- **C's literal check (1:43 PM ET message): no U3 literal names a minting row.** No line `git diff 697bfb3208f HEAD`
  adds names make-fn-value, rt-clo-mk*, rt-var-of, rt-var-of-as, rt-var-of-fn, prog--vs--closure--* or lookup-value.
  U3 adds 865 `(= <sym> "<name>")` compares across 46 eo-* defns: 374 in eo-intrinsic-class and 252 in eo-core-class.
- **No switch makes the shipped pair's i64 loop.** On the shipped pair `4be8653ef7c`, q-plain allocates 9 with
  `VS_T1=0`, with `VS_TYPES=0` and with `VS_RUNG=0`, and 4 with `VS_F5=0` (2:15 PM ET,
  `/tmp/claude-0/s/700752574573/scratchpad/qship.sh`). The path that unboxes it is one no switch controls. Pairs 3, 4
  and 5 lose it under every switch, so the producer lies in the source changes since the shipped pair: the base or
  unit 3.
- **The discriminator:** a base pair at `697bfb3208f` (worktree `/var/tmp/u3/basetree`, with its own launcher). The
  stale set is 556 records in 12 files. At pair 3's rate (873 records in 59:28) that is about 38 minutes of harvest,
  plus the link. It started at 2:16:21 PM ET; log `/var/tmp/u3/pipeb.log`. It reads q-plain, the 3-line E row,
  u2_loop_bound_test and escape_analysis_test on the base.

## 45. Probe pair 6: modi's owned cell, cell_map at the boxing, and a wrong size cause corrected

2026-12-14, 2:52–3:21 PM ET. The tree is `2d929505850`, carrying:
- `373b31d85`: a one-arity defn's expansion is read through its `(do …)` (agg-defn-expansion?);
- `95661a5e9`: `(hash-set)` → `#{}` in the three set builders;
- the base `908b1c030de`;
- `2d9295058`: the class-table literal cut.

Builder `8b55842160b76355`, 23,776,993 B, linked 3:12:27 PM ET. Its stale set was 14 records in 2 files, and
RECORDS-CHECK read definitions 23227, stale 0, doubled 0. The records of this tree are committed with this section.

- **The 3-line check passes:** `E 10543 418852 0 0`, and the program is 4,064,676 B. No `eo-` record's deps names
  `hash-set` or `hash-map` (`grep -lE '^(hash-set|hash-map)$' records/vs.analyzer/eo-*/deps`: 0).
- **modi engages.** The compile of `m.vs` under `VS_OWN_TRACE=1` prints `owned cell F ["sk" "code"]` and then
  `constructor seen in modi-shape`. The producer was F5's def noting: push*'s entry read
  `["u3.cm/push*" nil [:twice-defined] "unknown"]` (U3 doc amendment 2:25 PM ET).
- **The unit's files and the pins** (`VS_TEST_DIR=<dir> VALUESCRIPT_PATH=/var/tmp/u3/work6/link/byform.wasm bin/vs test -v <name>`):

  | file | pair 6 | pair 5 |
  | --- | --- | --- |
  | u3_effect_rows_test | 244/0 PASS | 244/0 PASS |
  | u3_ownership_test | 47/0 PASS | 47/0 PASS |
  | u3_in_place_test | 14/0 PASS | 14/0 PASS |
  | u3_cell_map_test | 54/2 FAIL | 50/6 FAIL |
  | u2_bound_edge_fn_frame_test | 9/0 PASS | 9/0 PASS |
  | agg_defn_expansion_test | 15/0 PASS | — |
  | escape_analysis_test | 83/8 FAIL | 83/8 FAIL |
  | u2_loop_bound_test | 5/3 FAIL | 5/3 FAIL |
  | u3_rows.vs | slab OOM (the source map's tool) | slab OOM |

  - cell_map's two, run directly: q-vol 10,000 allocations 9,865, and q-cellmap 9,651. Both are `(< n 100)`.
  - escape_analysis's eight are allocation bounds of the same shape: q-cond 6,257, q-exit-let 9,648,
    q-param-named-cell 9,656, q-read-thru 9,648, …
  - u2_loop_bound's three are its own `grown` bounds (TS-U2.8).
- **The boxing: no switch of this unit's moves it.**
  - q-plain allocates 9,647 per 10,000 iterations, and q-vol 15,773, on both pairs 5 and 6.
  - On pair 5: `VS_OWN=0` (every U3 rewrite off) 9,647; `VS_ZH=0` 9,647; `VS_F1=0` 9,650.
  - On pair 6: `VS_T1=0`, `VS_TYPES=0` and `VS_RUNG=0` each give 9,647.
  - Under `VS_RUNG=why`, the shipped pair prints `T1-OFF fn/1 no-acc mts=242,242` for q-plain's frame. Pairs 5 and 6
    print no line for it at all: no RUNG-OFF, no SCOPE-OPEN, no T1-OFF.
  - U3 changes only `analyzer.vs` over the base. The rung's frame entry (`wuni-param-env`, `w5-body-rung-frame?`,
    `w5-guard-install` with THE SLOT FACTS' mask) changed in the base since the shipped pair's source `4be8653ef`
    (unit 2's `1177260e5`, `816e7ec16`, `c57c56acc`, `0d0df8a48`). So the producer points to the base. That is unproven
    until a base-only pair's q-plain count; the coordinator has it in hand.
- **CORRECTION: the size.** At 2:50 PM ET (mailbox) and in the U3 doc amendment of 2:55 PM ET, I named the
  `"vs.core/rt-re-pattern"` literal in `eo-intrinsic-class` as the root of the regex engine every program carried. The
  engine is 364 unnamed functions, 1,060,550 B, between `program/rx:study` and `program/rx:stepat`. Pair 6 carries the
  cut and still carries the run (`rx:` rows 18 / 6,857 B).
  - The call graph of the q program (`wasm-objdump -d`, walked from the rx functions up to the first named callers)
    reads: rx ← `prog:vs.core/rt-re-matches` and `prog:clojure.string/split`(/3) ← `vs.cost.infer/lf-of` and
    `vs.cost.infer/claim-of`.
  - That is the cost code which boot.vs `lk_compiler_key` roots. The coordinator measured this at 3:05 PM ET and
    fixed it in the base at `cb8901739ac`.
  - The step I skipped was tracing the callers. I attributed the run to the literal only because the literal is not
    in the base.
  - The cut itself is size-neutral on the same program: code section 3,770,472 → 3,770,356 B; invoke 32,053 →
    31,921 B; ROW 877 functions / 11,199 B on both. By the coordinator's 2:15 PM ET rule, it is reverted (U3 doc
    amendment 3:25 PM ET).
- **u3_rows** stops where the coordinator's landing speed gate stopped, at 3:21 PM ET: "the source map was not attached:
  out of memory: no memory left in the slab, building a vector". The coordinator traced that at 3:05 PM ET to the
  same `lk_compiler_key` roots (the tool built over the new core runs out of slab), so it waits on `cb8901739ac`.
- **Next pair's change list:** the cut's revert and the base `cb8901739ac`. Expected:
  - the rx run and the cost code leave the q program;
  - u3_rows runs to its rows;
  - the four files read as on pair 6;
  - cell_map stays 54/2 until the boxing's producer is fixed.

## 46. Probe pair 7: the cost code and the regex run leave the program; u3_rows' cause corrected

2026-12-14, 4:03–4:38 PM ET. The tree is `0fccbae3e90`. Over pair 6's tree it carries:
- `a73237027`: the revert of the class-table literal cut (§45);
- the base `d7e82a1d8f5`, which carries `cb8901739ac` (boot.vs: the cost, meter and sha256 namespaces are no roots of
  THE CORE) and marks the two cost files `{:vs/lang true}`;
- the base `620b5f09a51`: vs.cost.infer's exact arithmetic names the numeric tower. Without it, the harvest of a
  language-namespace infer refuses on `numerator`. Re-derived here: `src/vs/cost/infer.vs:67` called `numerator`,
  and nothing under src/vs defines it.

Before `bin/vs build`, `records/vs.cost.infer` and `records/vs.cost.axioms` were moved aside, not deleted, to
`/var/tmp/u3/records-aside-210312/`, per the coordinator's 3:43 PM ET note: the ns marker alone stales no record.
- The stale set read 96 records in 4 files (4:04:31 PM ET): analyzer.vs 7, cost/axioms.vs 19, cost/infer.vs 68,
  kernel boot.vs 2.
- HARVEST over analyzer.vs, cost/axioms.vs and cost/infer.vs: stale 0, no refusal. It wrote 68 infer records and 19
  axioms records.
- RECORDS-CHECK: definitions 23225, stale 0, doubled 0 (4:14:48 PM ET).
- Builder `24a6f9417efb2d0d`, 23,635,495 B, linked 4:25:15 PM ET. The records of this tree are committed with this
  section.

- **The 3-line check passes:** `E 10582 405634 0 0`. EO-HASH-LEAVES 0.
- **The size, measured on the same programs as §45** (wasm-objdump's Code entries joined to the names file):

  | | pair 6 | pair 7 |
  | --- | --- | --- |
  | the 3-line program | 4,064,676 B | 2,470,895 B |
  | q's code section | 3,770,356 B | 2,201,485 B |
  | q's functions | 23,300 | 23,213 |
  | q's `vs.cost.*` rows | 120 functions, 151,940 B | 122 functions, 427 B |
  | q's `program/rx:` rows | 18, 6,857 B | 18, 54 B |
  | q's named functions | 2,406,900 B | 1,936,457 B |

  - The unnamed part of q's code, which holds the regex engine, goes from 1,363,456 B to 265,028 B. §45 traced that
    engine's callers to `vs.cost.infer/lf-of` and `claim-of`, through `rt-re-matches` and `clojure.string/split`.
  - So §45's expectation holds: the cost code and the regex run leave the program. The names stay as stubs.
- **modi engages:** `owned cell F ["sk" "code"]`, then `constructor seen in modi-shape`.
- **The unit's files and the pins** (`VS_TEST_DIR=<dir> VALUESCRIPT_PATH=/var/tmp/u3/work7/link/byform.wasm bin/vs test -v <name>`):

  | file | pair 7 | pair 6 |
  | --- | --- | --- |
  | u3_effect_rows_test | 244/0 PASS (second run) | 244/0 PASS |
  | u3_ownership_test | 47/0 PASS | 47/0 PASS |
  | u3_in_place_test | 14/0 PASS | 14/0 PASS |
  | u3_cell_map_test | 54/2 FAIL | 54/2 FAIL |
  | u2_bound_edge_fn_frame_test | 9/0 PASS | 9/0 PASS |
  | agg_defn_expansion_test | 15/0 PASS | 15/0 PASS |
  | escape_analysis_test | 83/8 FAIL | 83/8 FAIL |
  | u2_loop_bound_test | 5/3 FAIL | 5/3 FAIL |
  | u3_rows.vs | slab OOM, no row | slab OOM, no row |

  - effect_rows' first run, the first test after the build (4:26:11–4:30:57 PM ET), read `FAIL(timeout 120s)`.
    Three runs after it all passed:
    - its compile alone with `bin/vs compile`: 23 s, `E 11727 474793 0 0`, a 13,456,491 B module;
    - that module run with vs-aot: 1 s, 244 passed, 0 failed;
    - `bin/vs test -v u3_effect_rows_test` again: 20 s, PASS 244/0 (4:38:09–4:38:29 PM ET).

    So the bound was paid by a cold first run, not by the test. Which cache was cold is not measured. On pair 6 the
    same first run took 3:04 and passed.
  - cell_map's two, run directly: q-vol 10,000 allocations 9,866, and q-cellmap 9,651. Both are `(< n 100)`.
- **The rung is unchanged.** g1 and g2 (`/var/tmp/u3/qg.vs`) compile to one function each, with 0 i64 ops. The
  shipped pair gives 2 functions each, with 39 and 71 i64 ops. q-plain still allocates 9,647 per 10,000 iterations.
  - Read again from pair 6's `VS_UNI_FRAME=why` trace of q-plain (`/var/tmp/u3/qgap-*`): the shipped pair frames 4
    roots and pair 6 frames 3. The shipped pair's extra frame is the one that prints `T1-OFF fn/1 no-acc`. So on pair
    6, q-plain's fn reaches no uni frame of its own.
  - Unit 1's `a8590647873` (the hook defs dropped) is not in this pair. The coordinator measures the rung with the
    landing that carries it.
- **CORRECTION: u3_rows' cause.** §45 attributed u3_rows' "the source map was not attached: out of memory: no memory
  left in the slab, building a vector" to boot.vs `lk_compiler_key`'s roots, and expected it to run once `cb8901739ac`
  was in. Pair 7 carries `cb8901739ac`, and u3_rows fails exactly as on pairs 4, 5 and 6.
  - The program compiles (`E 10702 414363 0 0`).
  - Then `vs: the mesh link's source map was not attached: vs-load: trap: unreachable`, the mesh link, the source
    map's slab OOM, and `vs-load: trap: unreachable`.
  - No U3ROW row prints.
  - The attribution was the coordinator's 3:05 PM ET finding for a different program (the landing's speed gate),
    carried over without a measurement of u3_rows itself. Next: compile u3_rows.vs on the pair with vs-aot and run it
    outside `bin/vs run`'s mesh, to see which step traps.

### 46a. u3_rows outside `bin/vs run`'s mesh: every group runs

2026-12-14, 4:43–4:46 PM ET, pair 7 (`24a6f9417efb2d0d`):
- u3_rows.vs compiled with vs-aot (`compile link byform.wasm r.vs`): `E 10702 414363 0 0`, 2,789,561 B.
- It ran under vs-aot one group at a time (`vs-aot --names r.names --dir <d>::/ r.wasm <group>`). Every group ran to
  `U3ROWS done <group>` with rc 0 and no trap: 58 rows, in `rows-p7-direct.txt`.
- So the program is sound, and the failure of the last four pairs is in `bin/vs run`'s path, at its mesh link's
  source map. Not measured: why that path runs out of slab. The coordinator's 3:57 PM ET note says a `--link` pair
  has no core, so a program links over the builder. That fits, but it is not shown.

The allocation rows against step 1's on the shipped pair (`rows-all.txt`; allocations do not depend on load):

| row | shipped pair | pair 7 | the hand gate / floor (pair 7) |
| --- | --- | --- | --- |
| modi-shape(constructor) | 88,424 | 19,310 | H6-owned-cell 13,044 · H1-floor 3,023 |
| modi-literal | 87,646 | 13,104 | H7-owned-cell-literal 13,040 |
| build3(fbip-helper) | 34,402 | 346 | build3-hand 344 |
| supersede-user | 77,833 | 10,083 | supersede-core 10,081 |
| drop-user | 20,007 | 20,009 | drop-core 30,009 |
| q-vol | 8 | 15,772 | — |
| q-cellmap | 12 | 9,651 | — |
| mb7(cell-map,helper) | 345 | 514 | — |

- The first four rows are unit 3's.
  - modi's constructor shape drops 78% and sits 6,266 blocks above its hand gate.
  - The literal shape is at its hand gate.
  - The FBIP helper and the user supersede are at their floors.
- q-vol, q-cellmap and mb7 regress against the shipped pair. These are the loops that lost the rung (pairs 3–7: no
  loop frame carries an i64 op), not a U3 row. cell_map's two red assertions are q-vol and q-cellmap.

### 46b. u3_rows through `bin/vs run` with `VS_SOURCEMAP=0`

The coordinator's 4:53 PM ET ruling: the source-map out-of-memory is a base defect, and C owns it. Until it is fixed,
tests run with `VS_SOURCEMAP=0`.
- Run: `VS_SOURCEMAP=0 VALUESCRIPT_PATH=/var/tmp/u3/work7/link/byform.wasm bin/vs run …/u3_rows.vs all`, 5:04:39–5:07:49
  PM ET.
- Result: rc 0, 52 rows, `U3ROWS done all`, no trap. The rows are in `rows-p7-run-nosm.txt`.

Every allocation row matches §46a's vs-aot compile except these six, where the two compile paths differ:

| row | vs-aot `compile link` (§46a) | `bin/vs run` |
| --- | --- | --- |
| modi-shape(constructor) | 19,310 | 13,397 (and 13,054 in the cell group) |
| floor(transient) | 6,249 | 344 |
| sb-vec-conj | 6,249 | 344 |
| modi-literal | 13,104 | 13,092 |
| modi-captured | 87,608 | 87,607 |
| sb-map-assoc | 11,344 | 11,358 |

- On the path a user runs, modi's constructor shape reaches its hand gate: H6-owned-cell is 13,044 against the
  shipped pair's 88,424.
- Not measured: why the direct `compile link` path allocates more for three rows (modi-shape, floor(transient),
  sb-vec-conj).

### 46c. CORRECTION to §46a/§46b: the three-row gap is the base's single-thread link, not unit 3

§46a compared rows from two different paths. Its shipped-pair column (`rows-all.txt`) went through `bin/vs run`, which
builds the mesh link's threads module and runs it on the workers. Pair 7's column (`rows-p7-direct.txt`) went through the
single-thread `compile link`. Measured on both pairs by one path (`bin/vs compile` with `VS_SOURCEMAP=0`, then
`vs-aot r.wasm <group>`, tree ed8c6843460, 8:02–8:07 PM ET 2026-12-14; `rows-paths-2x2.txt`):

| row | shipped, single-thread | pair 7, single-thread | shipped, mesh | pair 7, mesh |
| --- | --- | --- | --- | --- |
| floor(transient) | 6,249 | 6,249 | 343 | 344 |
| sb-vec-conj | 6,249 | 6,249 | 343 | 344 |
| modi-shape(constructor) | 93,865 | 19,310 | 88,424 | 13,397 |

- floor(transient) and sb-vec-conj are equal on both pairs within each path. The 6,249 against about 343 is the shipped
  base's single-thread link against its mesh link. It is not unit 3's, and §46a's "regression" on those two rows was a
  phantom from comparing across paths.
- modi-shape drops on both paths: −74,555 single-thread (−79 %) and −75,027 on the mesh (−85 %). The rest of the
  single-thread gap, about 5,400–5,900 on both pairs, is the same base cost.
- Both compiles: E rows `E 844 23426 0 0` (shipped) and `E 10702 414363 0 0` (pair 7), fields 3 and 4 zero.
- Not measured: why the base's single-thread link allocates about 18 times more for a transient conj. That is a base
  observation, reported to the coordinator, not a unit-3 defect.

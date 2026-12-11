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

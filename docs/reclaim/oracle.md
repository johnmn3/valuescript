# The reclamation oracle — slice 2

**Validated** (2026-10-06, 5:48–6:05 PM ET — [README.md](README.md) §5): retire_oracle_*_test.vs: all eight pass on the work's land #2 — pins 31/0, rows 92/0, the rest as at BASE.

Lane `reclaim-semantics` ([README.md](README.md)), slice 2, branch `reclaim-semantics-oracle`. Times are
US Eastern, 2026-10-06. "BASE" is the committed builder at `6bb84879a` with this work's README (`948192b9`); every
number below is verified here unless marked "by reading".

The oracle is a set of `.vs` test files, not a tool. Each plays SCRIPTS — vectors of ops, one data row each — against
an atom, through every route the swap protocol (core.vs family STATE) hands a value to user code, and checks three
things:

- **(a) No use-after-free.** Every value a script ever held is kept with its EXPECTATION: the MODEL's value for it (the
  same ops applied to an independent copy that never enters an atom, so nothing ever releases it), or, for a value
  only the protocol saw (a validator's candidate, a watch's `old` / `new`), a SNAPSHOT taken at hand-out (fresh nodes,
  a map encoded over its key universe, big strings copied). After the script — watches and validator removed, 2,000
  statement swaps, and fresh allocations of every size class, so a released block _is_ reused and overwritten —
  every held value is read element by element against its expectation (every key through the value's own nodes,
  every index, every member, every string's bytes), the atom's value against the model's, and every op's outcome
  (written, thrown, rejected, a CAS won or lost) must have been the model's at the time. A read that throws is a
  failed check, never a stop of the file.
- **(b) Bounded high-water.** A sequence that should reclaim (statement swaps of a fn the protocol knows, no
  validator, no watch) holds the linear memory flat over 18,300–20,400 writes; with README §4's
  `alloc_class_audit`, the node size classes (7–14) gain at most a handful of live blocks. Sequences that keep by
  design print what they claim (recorded below) and assert only their reads.
- **(c) The positional-diff contract** on constructed old/new pairs: exact path lengths, nothing shared nominated,
  the owned-blob rule, the scan budget — through the destructive `retire_diff_stats` (BASE) and the non-destructive
  `retire_collect` (README §4).

## The files

| file                                | holds                                                                                                                                                                                                                                                                                                                                                                              | BASE verdict (`vs test` at `8f0bea12`, 4:36–4:38 PM)            |
| ----------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------- |
| `retire_oracle_test.vs`             | the interpreter (its header lists the ops) + the fixed scripts of retire_escape_test / swap_escape_test, one row each (27)                                                                                                                                                                                                                                                         | PASS 27/0                                                       |
| `retire_oracle_probes_test.vs`      | the interpreter + the fixed scripts of retire_embed_test / retire_vector_test, README §2's P1 P4, the other re-entries (by swap fn, reset!, compare-and-set!, a watch; of a thrown, kept, watched, initial or other atom's version), the CAS races, writes and derefs from inside the protocol, a second atom, update over a fn the protocol does not know, a set-valued atom (34) | PASS 34/0                                                       |
| `retire_oracle_seeds_test.vs`       | the interpreter + 13 seeded scripts (xorshift32, fixed seeds; 300, 400 and 800 ops): a 24-entry map, a 324-entry map, a set                                                                                                                                                                                                                                                        | PASS 13/0                                                       |
| `retire_oracle_seeds_watch_test.vs` | the interpreter + 12 seeded scripts with watches (keep, write again, deref inside): a map, a vector, a set                                                                                                                                                                                                                                                                         | PASS 12/0                                                       |
| `retire_oracle_pins_test.vs`        | the interpreter + the validator scripts and the defects the fix closes — P2, P3, P5, the validator re-entry, P6 (the one-shot watch), the initial value under a validator — seeded scripts with validators and with one-shot watches, (b) under a validator                                                                                                                        | WALLED (run trap) — expected; per deftest: "Pins at BASE"       |
| `retire_oracle_highwater_test.vs`   | (b) by `memory_pages`: six reclaiming sequences, eight by-design keeps                                                                                                                                                                                                                                                                                                             | PASS 32/0                                                       |
| `retire_oracle_diff_test.vs`        | (c) by `retire_diff_stats` and `alloc_c15_audit`                                                                                                                                                                                                                                                                                                                                   | PASS 422/0                                                      |
| `retire_oracle_rows_test.vs`        | what needs README §4's rows: the epoch reader ring (to `retire_min_safe_epoch` at `0c9e27e1`: epoch 0 scanned), `retire_collect`, (b) per size class by `alloc_class_audit`                                                                                                                                                                                                        | WALLED (run: `js/kr.retire_epoch_current`) — needs the new rows |

`VS_TEST_TIMEOUT=60 vs/bin/vs test -v 'retire_oracle'` ran the eight in 1 min 25 s (4:36–4:38 PM), each file about 7–16 s
compile and run on this box (`vs run`, 4:13–4:35 PM); the seeded files end at 11,505 and 18,241 of the memory's 32,768 pages (a
compiled program frees nothing but an atom's replaced versions, so the scripts are split one process per file). The
rows file was checked to compile and run with the new rows stubbed (the epoch ring modeled in `.vs` after
`0c9e27e1`'s `retire_min_safe_epoch`; its epoch deftest passed against the model, 4:26 PM).

**Round 6 (L04 watch-write, 2026-10-13 ET).** The BASE verdicts above predate C10: a watched write retires since L04 round 4, and
the integrated builder read the watch rows wrong (held versions freed) and `retire_oracle_seeds_watch_test.vs` trapped (seed 200,
op 20 first wrong, op 73 the trap) — the mark moved past the version being retired (`test-xfail/retirement-epochs/
l04_watch_write_keeps_held_versions_test.vs`). Two oracle retargets follow from the model: a version a watch keeps goes into an
atom too (`log!`, ctx `:wlog`: a watch log is another atom, so the ledger holds it), and `:fn :nested` is not played under a watch
(L07's 1,001 CAS retries each call the watches: 144 MB to 1 GB of slab an op). On the micro-linked builder: test 27/0, probes 34/0,
seeds 13/0, seeds-watch 12/0. `retire_oracle_pins_test.vs` still ends in slab OOM, with or without the watch fix: its scripts add up
past the 32,768 pages in one process (a validated nested write alone is 10,016 pages since the retry loop).

**A new sequence is one data row.** A fixed script is `[label domain opts ops]` in a `*-rows` vector; a seeded one is
`(gen seed n table)` over a weighted table of op builders. A failing script prints its label (its seed), each note
(`step k: …` where an outcome diverged from the model) and each held value that did not read back (its route, the
step it was handed out, its expectation). The interpreter is one source assembled into each file that plays scripts;
the copies are identical.

## Coverage — op kind × assertion → deftest

`main` = retire_oracle_test, `probes`, `seeds` / `seeds-watch`, `pins`, `hw` = highwater, `diff`, `rows`.

| op kind                                                                                                                                                                                                                                                                     | (a) no use-after-free                                              | (b) high-water                                                                                | (c) diff contract                                                                                                |
| --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------ | --------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------- |
| swap! of a known fn in statement position (`assoc dissoc conj disj pop assoc-in update update-in inc`)                                                                                                                                                                      | main: every row's churn; probes; seeds (all)                       | hw: assoc, dissoc+assoc, update, pop+conj, refill, disj+conj; rows: the same per class        | diff: assoc / conj / pop / dissoc / disj paths, the whole tree; rows: `retire_collect` at every index            |
| a deref from INSIDE the protocol: a validator's, a watch's, a swap fn's, a statement swap's operand's                                                                                                                                                                       | probes (3 rows), pins (1 row), seeds                               | —                                                                                             | —                                                                                                                |
| a second atom: a version of the first reset! into it and churned there; its version re-entered into the first                                                                                                                                                               | probes (2 rows), seeds                                             | —                                                                                             | —                                                                                                                |
| swap! of a known fn in value position, held                                                                                                                                                                                                                                 | main "a held swap! value", "every swap! value a loop keeps"; seeds | hw BY DESIGN                                                                                  | —                                                                                                                |
| swap! in value position, dropped                                                                                                                                                                                                                                            | probes "value-position swaps dropped"; seeds                       | (as held)                                                                                     | —                                                                                                                |
| swap! of five operands (the variadic row)                                                                                                                                                                                                                                   | —                                                                  | hw BY DESIGN                                                                                  | —                                                                                                                |
| a big string: made in the swap's window (the atom's own), held by the program, kept by a store in the window, in value position, moved, watched                                                                                                                             | main (9 rows), seeds                                               | —                                                                                             | diff: dropped → released unless reached (two keys, moved, kept), popped → kept; rows: `retire_collect` counts it |
| a swap fn the protocol does not know: identity, closure assoc, embed (an undo history), embed a derived version, `[v]`, `(conj v v)`, keep / throw / throw-in-ex-data its argument, answer a program value, `merge` defaults, move a big string, write the atom from inside | main, probes, seeds                                                | hw BY DESIGN (closure, `merge`)                                                               | —                                                                                                                |
| update / update-in over a fn the protocol does not know                                                                                                                                                                                                                     | probes, seeds                                                      | —                                                                                             | —                                                                                                                |
| RE-ENTRY of a held version — by a swap fn / reset! / a won compare-and-set! (deref'd, thrown, kept, a watch's old, the initial value, another atom's), by a one-shot watch writing `old` back                                                                               | probes P1 P4 + 8 rows, seeds                                       | —                                                                                             | —                                                                                                                |
| reset!: a fresh value, a literal `[]`, a held version                                                                                                                                                                                                                       | main, probes, seeds                                                | hw: refill                                                                                    | —                                                                                                                |
| deref                                                                                                                                                                                                                                                                       | everywhere (checked against the model at hand-out)                 | hw: a deref held across 20,400 writes                                                         | —                                                                                                                |
| compare-and-set!: won, to a fresh value, to a held version (re-entry), from a stale value (loses), with a write between its read and itself (loses), under a watch that writes                                                                                              | probes (5 rows), seeds                                             | —                                                                                             | —                                                                                                                |
| watches: keep old/new, write the atom again, keep and throw, deref inside, a ONE-SHOT one (P6), a one-shot that writes `old` back                                                                                                                                           | main, probes, pins, seeds-watch                                    | hw BY DESIGN (watched)                                                                        | —                                                                                                                |
| validators: a core predicate (`map?`), a closure, one that keeps candidates (after install / including set-validator!'s own check: P3), one that throws, one that derefs, cleared                                                                                           | pins (18 rows, 6 seeded scripts)                                   | pins: under `map?` must reclaim (bound 320 pages), a closure keeps BY DESIGN; rows: per class | —                                                                                                                |
| vectors across the trie's shapes: pop of 33 / 65 / 97 / 1,057, conj past a full trie, refilled, emptied                                                                                                                                                                     | probes                                                             | hw: pop+conj, refill                                                                          | diff: exact paths at every shape                                                                                 |
| a set-valued atom (the HAMT set arm: members inline): conj / disj, held, re-entered, under watches                                                                                                                                                                          | probes (2 rows), seeds, seeds-watch                                | hw: disj+conj                                                                                 | diff: set conj / disj paths                                                                                      |
| what the retire must never release: cached boxes, boxed ints, keywords, literals, collection values, one value at two keys                                                                                                                                                  | every script (the model shares them with the atom)                 | —                                                                                             | diff: never released; 3,000 retires replacing cached boxes                                                       |
| the scan budget, lists                                                                                                                                                                                                                                                      | —                                                                  | hw BY DESIGN                                                                                  | diff: inconclusive receipts (a 10,000-element vector, a 9,000-entry map, a list)                                 |
| nested maps (assoc-in / update-in): the replaced inner map is a value                                                                                                                                                                                                       | —                                                                  | hw BY DESIGN                                                                                  | —                                                                                                                |
| the epoch reader ring                                                                                                                                                                                                                                                       | —                                                                  | —                                                                                             | rows: pin / unpin / readers / min-safe (epoch 0 scanned) / the sweep floor                                       |

## (b) What a write claims — measured at BASE

`retire_oracle_highwater_test.vs`, 300-entry maps unless named, after one warm-up round; two runs (4:13 PM, 4:19 PM)
where they differ:

| sequence                                                     | writes          | pages       | per write    |                                                                                                                                                     |
| ------------------------------------------------------------ | --------------- | ----------- | ------------ | --------------------------------------------------------------------------------------------------------------------------------------------------- |
| statement assoc, a deref held                                | 20,400          | 32          | 102 B        | reclaims                                                                                                                                            |
| statement dissoc then assoc                                  | 20,400          | 32–48       | 102–154 B    | reclaims                                                                                                                                            |
| statement `(update k inc)`                                   | 20,400          | 128–144     | 411–462 B    | reclaims (a `get`'s temporary a write)                                                                                                              |
| statement pop then conj, a 300-element vector                | 20,400          | 0           | 0            | reclaims                                                                                                                                            |
| `reset! []` then 60 statement conj                           | 18,300          | 0           | 0            | reclaims                                                                                                                                            |
| statement disj then conj, a 300-member set                   | 20,400          | 32–48       | 102–154 B    | reclaims                                                                                                                                            |
| value-position assoc                                         | 2,400           | 544–576     | 14.9–15.7 KB | BY DESIGN: every version is marked                                                                                                                  |
| a closure swap fn                                            | 2,400           | 560–592     | 15.3–16.2 KB | BY DESIGN: no retire                                                                                                                                |
| a five-operand swap!                                         | 1,200           | 640         | 35 KB        | BY DESIGN: the variadic row marks                                                                                                                   |
| a watched atom                                               | 2,400           | 1,264–1,280 | 34.5–35 KB   | BY DESIGN: a watch was handed old and new                                                                                                           |
| a 4,500-entry map                                            | 1,200           | 432–448     | 23.6–24.5 KB | BY DESIGN: past the 8,192-visit scan                                                                                                                |
| a list, statement conj                                       | 2,400           | 32–48       | 0.9–1.3 KB   | BY DESIGN: the scan cannot read a list                                                                                                              |
| statement assoc-in / update-in, 100 nested maps              | 10,200 / 20,400 | 352 / 752   | 2.3 / 2.4 KB | BY DESIGN: the replaced inner map is a VALUE (retire.vs VALUE OWNERSHIP) — the outer path copies are released                                       |
| `(swap! a merge {k v})`                                      | 600             | 192–208     | 21–22.7 KB   | BY DESIGN: `merge` is not a fn the protocol knows                                                                                                   |
| statement assoc under a closure validator (scratch, 3:42 PM) | 2,400           | 32          | 873 B        | at BASE it "reclaims" UNSOUNDLY — the candidate is the mark (P2: the held deref read back as a non-collection); after the fix every version is kept |

The bound for the reclaiming rows is 320 pages, about 1/15 of what one path copy kept a write claims (~4,700 pages per
20,400 writes). The high-water rows carry their fn in the op itself: a scratch run (3:42 PM) put an interpreter's
dispatch through a `get` on a fns table at ~300 B an op.

## (c) The positional-diff laws — measured at BASE

- **Vectors, exactly.** `(assoc v i x)` releases 2 blocks (the root and the tail) when `i` is in the tail, else
  `2 + height/5` (the root and the trie's path); `(conj v x)` 2 while the tail has room, else `1 + height/5` (1 when the
  trie grows a new root, or is one leaf); `(pop v)` 2, or `2 + height/5` when the one-element tail is replaced by the
  trie's last leaf; a nil new value releases every node (`root + tail + leaves + interiors`: 3 / 6 / 39 / 99 at
  40 / 100 / 1,100 / 3,000 elements). All hold at every probed size and index (4:20 PM).
- **Maps.** A key's assoc releases its root and HAMT path: 2–4 blocks up to 3,000 entries — for keys 0, 3, 5, 7 at
  8 / 64 / 300 / 1,000 / 3,000 entries `{[0 8] 2, [0 64] 3, [0 300] 3, [0 1000] 3, [0 3000] 4, [3 8] 2, [3 64] 2,
  [3 300] 3, [3 1000] 4, [3 3000] 4, [5 8] 2, [5 64] 3, [5 300] 3, [5 1000] 3, [5 3000] 4, [7 8] 2, [7 64] 3,
  [7 300] 3, [7 1000] 3, [7 3000] 4}` — never shortening as the map grows, against a whole tree of 978 blocks at
  3,000 entries. Every candidate released (emitted = candidates = released), no free refused; dissoc, set conj and
  set disj alike.
- **Values.** A dropped big string is released (the class-15 census loses it) unless the new value (another key, moved)
  or the kept version reaches it; popped off a vector it is not released (the shape-change arm frees no value);
  cached boxes, boxed ints, keywords, literals and collection values are never released, and 3,000 retires replacing
  cached boxes leave `100`, `[0 1 2 3]` and `:t` reading back.
- **The budget.** A new 10,000-element vector or 9,000-entry map (its count past the visits left) is inconclusive and
  releases nothing; a 7,000-element vector and a 5,000-entry map are conclusive — an int key sits inline in its node,
  so a map of them costs the scan one visit an entry (the first cut of this file expected two and read a 5,000-entry
  map back after its released path: a test error, fixed at 4:18 PM). A new list: `[0 0 1 1 0 0]` (one candidate,
  inconclusive, nothing released).

## Pins at BASE

`retire_oracle_pins_test.vs` traps at BASE (`WALLED(run trap)`): held versions read back as other blocks' bytes, and a
later script's retire walks one. Its deftests and the rows past the trap point were run one per file (scratch copies,
`vs test`, 4:24 PM; the rows before the trap from the whole file, `vs run`, 4:14 PM):

| deftest / row                                                                                                                                                                                     | BASE                                                                                                  |
| ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------- |
| the-validator-routes-with-the-initial-value-held: keeps the candidate it accepts · keeps the candidate it rejects · throws on the candidate it rejects · a core-predicate validator, nothing held | FAIL ×4 — the atom's INITIAL value reads back wrong (finding 1)                                       |
| … a validator in force when another is installed over a value it rejects                                                                                                                          | pass (no candidate is ever marked)                                                                    |
| … a validator that derefs the atom while it validates                                                                                                                                             | pass (alone, 4:32 PM): the deref moves the mark back to the version, so the write's retire is skipped |
| the-pins-the-fix-closes: P2 (`map?`) · P2 (a closure)                                                                                                                                             | FAIL — the initial value and the deref                                                                |
| … P3                                                                                                                                                                                              | FAIL — the value set-validator! handed the validator                                                  |
| … P5                                                                                                                                                                                              | FAIL — the initial value and the deref                                                                |
| … the validator re-entry                                                                                                                                                                          | FAIL — the initial value and the re-entered deref                                                     |
| … P6, the one-shot watch                                                                                                                                                                          | FAIL — the initial value and the watch's `old`                                                        |
| … P6 beside a watch that stays                                                                                                                                                                    | pass (the atom stays watched, so nothing is retired)                                                  |
| … a validator that keeps every candidate, derefs between                                                                                                                                          | FAIL — 80 of 81 held values                                                                           |
| … a validator that rejects every other candidate, derefs between                                                                                                                                  | FAIL — 41 of 41 (alone); in the whole file, the trap                                                  |
| … a re-entered version under a validator that keeps candidates                                                                                                                                    | FAIL — 3 of 4                                                                                         |
| … a compare-and-set! under a closure validator, derefs held                                                                                                                                       | FAIL — 6 of 6                                                                                         |
| … a validated write from inside a swap fn                                                                                                                                                         | FAIL — the initial value and the deref                                                                |
| seeded-scripts-with-one-shot-watches                                                                                                                                                              | seed 700 pass; seed 701 FAIL — a watch's `old` held at step 125: the generator finds P6 by itself     |
| seeded-scripts-with-validators                                                                                                                                                                    | trap                                                                                                  |
| highwater-under-a-core-predicate-validator                                                                                                                                                        | the bound holds (96 pages for 20,400 writes, 308 B a write) but the held deref FAILs (P2)             |
| highwater-under-a-closure-validator-by-design                                                                                                                                                     | 16 pages for 2,400 writes (436 B a write: at BASE it releases, unsoundly), the held deref FAILs (P2)  |

## Findings

1. **The initial value under a validator: P2 without a deref.** The atom's initial value is a hand-out (its first
   escape mark), and at BASE a validator marks each CANDIDATE: from then on the retire keeps only what the candidate
   reaches, and the initial value's nodes still in the line are released by later writes. Every oracle script holds
   the initial value, so every validator script that marks a candidate reads it back wrong at BASE — four of the five
   rows of `the-validator-routes-with-the-initial-value-held`, two of them swap_escape_test.vs's validator cases as it
   plays them (that suite passes them because it never reads the initial value back). The fix's PENDING bit marks the
   version the atom holds instead, which covers it (README §3, I2).
2. **README §2's P2, P3, P5, the validator re-entry and P6 reproduce**, each as one row.
3. **No defect outside the pins.** Every script without a validator or a one-shot watch reads back whole at BASE: 61
   fixed scripts, 25 seeded scripts of 300–800 ops over maps, vectors and sets (with watches, CAS races, re-entries,
   derefs from inside the protocol, a second atom, big strings), and the diff contract's 422 checks. The seeded scripts do find the pins:
   with one-shot watches in the table, seed 701 reads a watch's `old` back wrong at step 125 (P6).
4. **Outside the work** (non-atom temporaries, measured here 3:50–4:03 PM, for whoever owns them): `pr-str` of a
   10,400-byte string allocates ~77 MB — quadratic — and `(apply str (repeat 10400 "b"))` about as much (the
   swap_escape and class-15 suites build their 12,000-byte base that way); a map's seq allocates ~19 KB an entry
   (`(into {} m)` of a 24-entry map 1 MB, `(keys m)` 455 KB, `=` of two such maps 312 KB); a `get` leaves 150–260 B,
   a `contains?` 52 B.

## Not covered

- The candidate table's overflow (`RT_CAND_CAP` 2,560 candidates): no constructed pair reaches it at a cost a test can
  pay.
- The epoch's wrap past 2^31 (`retire_min_safe_epoch` over a wrapping counter): increments cannot reach it.
- More than one thread: the program leg runs one.
- `swap-vals!` / `reset-vals!`: core.vs serves neither (only its arity table names them; by reading), so no program
  reaches the protocol through them.
- Seeded scripts never combine a watch that writes with a one-shot or throwing watch: the protocol calls them in the
  watches map's order, which the model does not know; fixed rows cover each beside a keeping watch.

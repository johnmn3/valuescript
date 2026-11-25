# The vanilla shape museum

John's ask (t79u): a museum of "vanilla" shapes that proves the speedups are general, and tracks the gains across
the battery. 1BRC is one exhibit among fifteen categories: disk to disk, disk to socket, socket to disk, disk to
atom, atom to socket, the injest parfusables, folds, allocation-free literals, small maps as state, accumulators,
strings, Rosetta Code kernels and lazy pipelines.

## Rules for exhibits

- **Plain, idiomatic Clojure in `.vs`.** Each probe is written the way a Clojure programmer writes it first. There
  are no raw-memory templates, no `__row-*` or ROW idioms, no type hints for speed, and nothing keyed to 1BRC.
  1BRC itself (`brc_plain`) is a plain persistent-map reduce, not the tuned vanilla_stream.
- **The same file runs on JVM Clojure.** `shim/vs/core.clj` stands in for the two alloc-tracking calls, and
  `shim/vs/net.clj` stands in for vs.net over `java.net.Socket`. `ref.sh` runs every probe unchanged on the
  `clojure` CLI and stores the output hash in `refs.tsv`. A VS run passes only if its hash equals the JVM's.
- **Deterministic inputs.** In-memory probes use an LCG or arithmetic sequences. File and socket probes read
  `lib/gen.py` data: brc, sales CSV, access log or prose, from their own LCG. The small size is 20k lines (about
  0.25–1.5 MB) and the medium size 100k lines (about 1.2–7.5 MB). Data is generated per run and deleted after.
- **Output is canonical.** Maps are sorted before printing, and doubles go through `format` with a fixed
  precision. No `hash` values are printed.
- **One measured region.** Every probe wraps exactly its work in `vs.core/start-alloc-tracking` /
  `stop-alloc-tracking` and `System/nanoTime`. It then prints its result and one line,
  `#museum units U allocs A ns T`. Allocation counts are first-class because they don't depend on load. Wall time
  is a bar only when load1 < 3.
- **Sockets go over 127.0.0.1.** `lib/peer.py` is the far end: a sink that stores what it received, or a source
  that serves a data file. Socket probes run under `term/hosts/wasmtime/vs-term --bridge`, the host that serves
  vs.net. The hash covers stdout plus the bytes the sink received or the file the probe wrote.

## Analyses and lanes

| tag | what it is                                                                                                                      | lane branch                   | switch      |
| --- | ------------------------------------------------------------------------------------------------------------------------------- | ----------------------------- | ----------- |
| F1  | reducible-site analysis: a `reduce` / `->>` chain over a reducible source becomes one fused loop                                | on the integration branch     | `VS_F1`     |
| F5  | purity gate: only pure step fns are fused or reordered                                                                          | on the integration branch     | `VS_F5`     |
| LIN | linearity / escape: a value nothing else sees can be updated in place or never built                                            | (analysis shared by SBV / ZH) | —           |
| PAR | parallel fused reduce: a fused, associative reduce split across workers                                                         | `grok/par-fused-reduce-z`     | `VS_PAR`    |
| FL  | fast lines: line reading (BufferedReader / line-seq / split-lines) without per-char work                                        | `grok/fast-lines-z`           | — (library) |
| SBV | static binding vectors: literal vectors at let / loop / fn-recur / reduce-accumulator sites live in slots, never allocated      | `grok/static-binding-vecs-z`  | `VS_SBV`    |
| ZH  | zero-heap: a reduce over an empty-collection init (`{}`, `[]`, `#{}`) runs on a transient; map-entry tuples are reused in place | `grok/zero-heap-z`            | `VS_ZH`     |

Vanilla runs set `VS_ROW` unset and `VS_F6=0` on every run. Each lane switch is unset in the base set and toggled 0/1
with `--sets lanes` where the tree's launcher serves it.

## The catalog (22 categories, 67 probes)

| #   | category                             | probes                                                                   | shape                                                                                            | should be optimized by                                                                                                       | lane today                                    |
| --- | ------------------------------------ | ------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------- |
| c01 | group-by fold                        | brc_plain, sales_rollup, log_status                                      | lines → parse → reduce into a map of small tuples or maps; merge-with of halves                  | F1/F5 fuse; ZH map + entry reuse; SBV for tuple entries; PAR split + merge                                                   | par, zh, sbv (tuples only)                    |
| c02 | disk → disk                          | csv_project, number_lines, log_to_tsv                                    | slurp or line-seq → map/filter/keep → format → spit or a writer                                  | FL line reading; F1 fuse the chain into the write; string building (c12)                                                     | fast-lines (read side only)                   |
| c03 | disk → socket                        | lines_to_sink, report_to_sink                                            | file → transform → partition-all batches → net/write; group-by report → one write                | FL; F1 fuse into the batch; ZH for group-by                                                                                  | fast-lines (read side only)                   |
| c04 | socket → disk                        | source_to_file, source_wordfreq                                          | net/read chunks → conj → apply str → split-lines → filter / frequencies → spit                   | LIN: chunk vector and joined string are single-use; ZH frequencies; streaming split                                          | **none**                                      |
| c05 | disk → atom                          | swap_counts, swap_stats                                                  | one swap! per row with update / fnil / update-in                                                 | LIN: an atom no other thread sees updates in place (transient behind swap!)                                                  | **none**                                      |
| c06 | atom → socket                        | snapshot_to_sink, events_to_sink                                         | swap! loop then a sorted snapshot sent; per-event swap! and a line per event                     | LIN (as c05); string building (c12)                                                                                          | **none**                                      |
| c07 | injest parfusables                   | map_filter_sum, keep_mapcat_remove, partition_window, transduce_xf       | ->> chains of injest's transducifiable fns (below) ending in a reduce / transduce / into         | F1/F5 fuse into one transducer loop; PAR across workers for the stateless part                                               | par                                           |
| c08 | folds                                | sum_frequencies, group_merge, reduce_kv                                  | reduce +, frequencies, group-by, merge-with, reduce-kv, zipmap                                   | F1 fuse; ZH transient accumulators; PAR merge-with                                                                           | par, zh                                       |
| c09 | literal tuples                       | particles, welford, minmax_reduce (SBV's g1, g2, h_reduce)               | [x y vx vy] loop state; [n mean m2] fn self-recur; [min max sum] reduce accumulator              | SBV                                                                                                                          | sbv                                           |
| c10 | small maps as state                  | bank_sim, record_bodies, fsm_scan                                        | 5-key map / defrecord / 6-key map as loop or reduce state, updated with assoc / update / case    | LIN + scalar replacement of maps and records (SBV's idea for keyed state)                                                    | **none**                                      |
| c11 | accumulators                         | conj_into, assoc_build, update_in_nested                                 | reduce conj [], into [], loop conj; reduce assoc {}; #{}; update-in / assoc-in                   | ZH transients; LIN for the loop-conj vector                                                                                  | zh                                            |
| c12 | strings                              | str_join_build, split_parse, format_pad                                  | str / str/join / apply str building; split on regex and parse-long; format                       | LIN string builder for single-use concatenation; split without regex for one-char patterns                                   | **none**                                      |
| c13 | Rosetta numeric                      | nbody, spectral_norm, mandelbrot, sieve, collatz, fannkuch, binary_trees | maps of doubles; mapv over ranges; double loops; set disj; long loops; vector flips; trees       | number unboxing in loops; SBV (fannkuch's reduce tuple); ZH (sieve's set); PAR (mandelbrot)                                  | partial: sbv, zh, par                         |
| c14 | Rosetta text                         | word_freq, anagrams, levenshtein                                         | regex split + frequencies; group-by on sorted letters; DP rows built with conj                   | FL; ZH frequencies / group-by; LIN for the DP row vector                                                                     | partial: zh                                   |
| c15 | lazy-seq pipelines                   | lazy_primes, fib_lazy, seq_combinators                                   | self-referential lazy-seq; iterate over a pair; interleave / cycle / partition / mapcat          | deforestation of iterate / take / map chains (F1 over infinite sources); SBV for the pair                                    | **none** (par only where it ends in a reduce) |
| c16 | swap! on an unshared atom            | atom_counter, atom_map_accum, atom_vec_conj                              | an atom created in a fn, swap!/reset! per element, deref once; never shared                      | **gap**: escape analysis proves the atom local → demote to a local (or transient) and drop the CAS                           | **none**                                      |
| c17 | maps / records as loop state         | map_loop_state, record_reduce, nested_state                              | 5-key map in loop/recur; defrecord via ->Stats in reduce; nested update-in / assoc-in            | **gap**: scalar replacement of keyed state (fields as slots, SBV generalized from vectors to maps/records)                   | **none**                                      |
| c18 | str/format building, regex splits    | format_report, str_concat_rows, regex_fields                             | format per row; str of 7 single-use pieces; split on #"\s+" / #"[,;]", re-seq                    | **gap**: linear string builder for single-use str/format results; literal-regex specialization (one-char class → index scan) | **none**                                      |
| c19 | boxed doubles                        | leibniz_pi, trapezoid, kahan_mean_var                                    | double loop locals; reduce + over a map of doubles                                               | **gap**: unboxing: type inference of double loop locals and fused reduce accumulators (f64 slots, no box per op)             | **none** (par splits trapezoid only)          |
| c20 | lazy-chain fusion                    | iterate_chain, interleave_pairs, self_ref_fibs                           | iterate → map → filter → take → reduce; interleave + partition; self-referential lazy-cat        | **gap**: deforestation over infinite sources (iterate/range/cycle as generators, take as a counter); memoized self-reference | **none**                                      |
| c21 | throwaway per-event lines on sockets | event_writes, event_format_batched, source_lines_to_writer               | one str line per event written at once; format lines joined per batch; per-line .write to a file | **gap**: write-through string building (append into the socket/writer buffer, no line object)                                | **none** (fl reads only)                      |
| c22 | trap regression                      | zipmap_big, zipmap_threshold, iterate_nth, lazy_seq_deep                 | zipmap 500k; nth of iterate 1M; lazy-seq / interleave 1M                                         | **runtime bug**, not an analysis: slab out-of-memory for long lazy chains; a message-less `unreachable` in zipmap at 500k    | **none** (owner: runtime)                     |

The injest list, from `injest.data`: **par-regs** (fusable and parallel under `=>>`) are map, filter, keep, remove,
mapcat, cat, replace, take-while, halt-when, dedupe, random-sample, disj!, dissoc!. **def-regs** (fusable under
`x>>`) are those plus take, drop, drop-while, take-nth, partition-all, partition-by, distinct, interpose,
map-indexed, keep-indexed. c07 exercises map, filter, keep, mapcat, remove, take-while, dedupe, partition-all,
partition-by, map-indexed and take-nth. distinct is in c07 and c14, interpose in c12 and c15.

### Units per probe

Units are lines for every file and socket probe. For the rest:

- elements or iterations: c07, c08, c09, c10, c11, c12;
- steps: nbody; matrix-element evaluations (n² × 40): spectral_norm; points (side²): mandelbrot; n: sieve and
  collatz; permutations (n!): fannkuch; nodes built: binary_trees;
- words: anagrams; pairs: levenshtein; primes: lazy_primes; terms: fib_lazy; elements: seq_combinators.

The sizes are in `bench/museum/manifest.tsv`.

## Running it

```
bench/museum/ref.sh [ID-REGEX] ["s m"]          # JVM reference hashes -> refs.tsv (once per probe change)
bench/museum/run.sh <vs-tree> [--sizes "s m"] [--sets base|lanes] [--only ID-REGEX] [--workers "1 4"]
```

`run.sh` starts itself in the background and prints its log path, under `$MUSEUM_WORK`, by default
`/workspace/jobs/vol/1brc/museum-work`. Every log line carries ET.

- **`<vs-tree>`** is any checkout. Its `src/vs/kernel/wasm/valuescript.wasm` is the builder, named by the first 16
  hex of its sha256. Nothing is minted, linked or landed; landings go through stream 1.
- **`--workers 4`** runs the probes in the par lane through `vs mesh` as well.
- **Output:** each run appends to `results.tsv` with the builder, date in ET, probe, size, n, switches, workers,
  hash ok, hash, allocs, units, allocs per unit, ns per unit, load1, whether the timing is valid and rc. It then
  re-renders `SCOREBOARD.md`, which has one column per builder, so progress reads left to right.

## Baseline (2026-11-24, 2:15–3:04 PM ET, builder a1e26109 = CP18 on claude/zealous-lamport-t99phl)

The builder ran from tree `wt-sbv`, whose launcher differs from the tip only by naming VS_SBV in GUEST_SWITCHES.
The base set unsets every lane switch. Nothing was minted.

**Correctness:** 89 of 92 runs (46 probes × 2 sizes) hash-equal to JVM Clojure. All 46 pass at the small size.

**Three traps.** All are medium-size and all are the same failure class, rc 134, a wasm `unreachable` trap:

| probe           | n         | where it traps                           |
| --------------- | --------- | ---------------------------------------- |
| reduce_kv       | 500,000   | `program/zipmap` (the 50k run passes)    |
| fib_lazy        | 1,000,000 | a 1M-deep lazy-seq / iterate realization |
| seq_combinators | 1,000,000 | interleave / partition / mapcat over 1M  |

This is a runtime limit hit by large collections or lazy chains, not a probe bug: JVM Clojure runs all three. It
is reported for the owning lane and not fixed here (two failures the same way means stop).

**Allocations per unit, medium size** (load-independent; full table in `bench/museum/SCOREBOARD.md`):

| category       | allocations per unit                                                                                      |
| -------------- | --------------------------------------------------------------------------------------------------------- |
| c01            | brc_plain 42.7, log_status 130, sales_rollup 396 (map-valued state with update-in)                        |
| c02            | log_to_tsv 40.7, csv_project 63.7, number_lines 410 (writer and format per line)                          |
| c03 / c04      | lines_to_sink 53, source_to_file 71, report_to_sink 161, source_wordfreq 403                              |
| c05 / c06      | snapshot_to_sink 91, events_to_sink 139, swap_stats 274, swap_counts 576 (the worst of the I/O shapes)    |
| c07            | map_filter_sum 8.8, partition_window 18, transduce_xf 27, keep_mapcat_remove 71                           |
| c08            | group_merge 79, sum_frequencies 144                                                                       |
| c09            | minmax_reduce 8.7, particles 21.6 (≈ SBV g1 on ef7d4a5d: 21.64M), welford 30                              |
| c10            | bank_sim 66, fsm_scan 75, record_bodies 231                                                               |
| c11            | conj_into 20, assoc_build 40, update_in_nested 75                                                         |
| c12            | split_parse 71, str_join_build 182, format_pad 209                                                        |
| c13 (per unit) | collatz 0.99, binary_trees 3.1, spectral_norm 10.9, sieve 48, mandelbrot 281, fannkuch 2,097, nbody 5,216 |
| c14            | anagrams 239, word_freq 486, levenshtein 3,163 per pair                                                   |
| c15            | lazy_primes 5,719 per prime                                                                               |

**Timings:** the box was shared, with load1 between 2.2 and 10.7. Only 7 of 92 runs were calm, all c11–c12 at the
end of the window: update_in_nested 51.9 µs, str_join_build 79.6 µs, split_parse 63.0 µs and format_pad 259 µs per
unit at the medium size. Every other ns/unit is marked `~` and is informational. Even the calm numbers are 1–3
orders above the ≤113 ns/row target. The first-class progress signal is allocations per unit.

## Gap exhibits baseline (2026-11-24, 3:13–3:33 PM ET, builder a1e26109, base switches)

All 21 new probes hash-equal to JVM Clojure at the small size; 40 of 42 runs pass. load1 was 3.5–13 throughout,
so no timing is valid. Allocations per unit, medium size:

| category | allocations per unit                                                                                   |
| -------- | ------------------------------------------------------------------------------------------------------ |
| c16      | atom_vec_conj 20.5, atom_counter 23.4, atom_map_accum 72 per swap!-ed element                          |
| c17      | map_loop_state 94 per step, nested_state 152 per round, record_reduce 360 per element                  |
| c18      | str_concat_rows 21.5, format_report 199 per row, regex_fields 804 per record                           |
| c19      | leibniz_pi 5.5, kahan_mean_var 10.0, trapezoid 21.2 per term: boxes in loops of pure double arithmetic |
| c20      | self_ref_fibs 51, iterate_chain 88, interleave_pairs 250 per element                                   |
| c21      | source_lines_to_writer 123 per line, event_format_batched 187, event_writes 589 per event              |
| c22      | zipmap_big 16.4, iterate_nth 47, lazy_seq_deep 246 per element (small size)                            |

**The trap, isolated (c22).** It is two failures, not one:

- **lazy_seq_deep at 1M:** `out of memory: no memory left in the slab, building an atom. A compiled program frees
  only what an atom's write replaces.` A long lazy chain allocates about 246 objects per element, and the slab
  runs out before 1M. This is fib_lazy's and seq_combinators' failure.
- **zipmap_big at 500k:** a wasm `unreachable` inside `program/zipmap`, with no message. It passes at 50k and is
  reduce_kv's failure.
- **zipmap_threshold (banked):** the same zipmap over range-built lists passes at exactly n=190,686 and traps at
  n=190,687 (Muse SBV seat's localization, specs/static-vecs/PROGRESS.md appendix). The trap is in the kernel's
  `zipmap_o`, in the array-map order bookkeeping `aord_w` (lim=8). A kernel defect, on CP20's list as a
  program_runtime unit. Size s is the last passing n, size m the first trapping n; m turns green when it lands.
- **iterate_nth at 1M passes,** so fib_lazy's trap came from its lazy-seq half, not from iterate.

Reducing allocations per element (c20 fusion) would move the slab limit. zipmap needs its own diagnosis.

## Gaps: shapes no lane covers yet

The gaps below are now exhibits of their own: c16 (unshared atoms), c17 (keyed state), c18 (string building), c19
(boxed doubles), c20 (lazy fusion), c21 (socket event lines) and c22 (the trap). Each needs the analysis named in
its catalog row; none has a lane yet.

- **c04 socket → disk and c06 atom → socket.** Chunked net/read joined once, and snapshot serialization. Nothing
  makes single-use intermediates (the chunk vector, the joined string, the per-event line) allocation-free.
- **c05 disk → atom.** swap! with a pure update fn on an atom no other thread sees. A linear in-place update
  (a transient behind swap!) would take swap_counts from 576 per row toward the frequencies shape. This is the worst
  I/O shape measured.
- **c10 small maps and records as state.** Scalar replacement of keyed state: SBV does it for literal vectors only.
  record_bodies allocates 231 per step, bank_sim 66.
- **c12 strings.** A single-use str / str/join / format builder, and split on a one-char regex without the regex
  engine.
- **c13 numerics beyond tuples.** Maps of doubles (nbody, 5.2k allocations per step), boxed doubles in mandelbrot's
  loop (281 per point), fannkuch's vector flips (2.1k per permutation).
- **c15 lazy pipelines.** Deforestation of iterate / take / map / interleave chains and self-referential lazy-seqs.
  PAR covers only chains that end in a reduce, and these three also hit the trap above.
- **Runtime trap at about 500k–1M lazy or zipmap elements.** Not a lane: a robustness bug for whoever owns the
  runtime. It blocks the medium size of three exhibits.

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

## The catalog (15 categories, 46 probes)

| #   | category            | probes                                                                   | shape                                                                                         | should be optimized by                                                                      | lane today                                    |
| --- | ------------------- | ------------------------------------------------------------------------ | --------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------- | --------------------------------------------- |
| c01 | group-by fold       | brc_plain, sales_rollup, log_status                                      | lines → parse → reduce into a map of small tuples or maps; merge-with of halves               | F1/F5 fuse; ZH map + entry reuse; SBV for tuple entries; PAR split + merge                  | par, zh, sbv (tuples only)                    |
| c02 | disk → disk         | csv_project, number_lines, log_to_tsv                                    | slurp or line-seq → map/filter/keep → format → spit or a writer                               | FL line reading; F1 fuse the chain into the write; string building (c12)                    | fast-lines (read side only)                   |
| c03 | disk → socket       | lines_to_sink, report_to_sink                                            | file → transform → partition-all batches → net/write; group-by report → one write             | FL; F1 fuse into the batch; ZH for group-by                                                 | fast-lines (read side only)                   |
| c04 | socket → disk       | source_to_file, source_wordfreq                                          | net/read chunks → conj → apply str → split-lines → filter / frequencies → spit                | LIN: chunk vector and joined string are single-use; ZH frequencies; streaming split         | **none**                                      |
| c05 | disk → atom         | swap_counts, swap_stats                                                  | one swap! per row with update / fnil / update-in                                              | LIN: an atom no other thread sees updates in place (transient behind swap!)                 | **none**                                      |
| c06 | atom → socket       | snapshot_to_sink, events_to_sink                                         | swap! loop then a sorted snapshot sent; per-event swap! and a line per event                  | LIN (as c05); string building (c12)                                                         | **none**                                      |
| c07 | injest parfusables  | map_filter_sum, keep_mapcat_remove, partition_window, transduce_xf       | ->> chains of injest's transducifiable fns (below) ending in a reduce / transduce / into      | F1/F5 fuse into one transducer loop; PAR across workers for the stateless part              | par                                           |
| c08 | folds               | sum_frequencies, group_merge, reduce_kv                                  | reduce +, frequencies, group-by, merge-with, reduce-kv, zipmap                                | F1 fuse; ZH transient accumulators; PAR merge-with                                          | par, zh                                       |
| c09 | literal tuples      | particles, welford, minmax_reduce (SBV's g1, g2, h_reduce)               | [x y vx vy] loop state; [n mean m2] fn self-recur; [min max sum] reduce accumulator           | SBV                                                                                         | sbv                                           |
| c10 | small maps as state | bank_sim, record_bodies, fsm_scan                                        | 5-key map / defrecord / 6-key map as loop or reduce state, updated with assoc / update / case | LIN + scalar replacement of maps and records (SBV's idea for keyed state)                   | **none**                                      |
| c11 | accumulators        | conj_into, assoc_build, update_in_nested                                 | reduce conj [], into [], loop conj; reduce assoc {}; #{}; update-in / assoc-in                | ZH transients; LIN for the loop-conj vector                                                 | zh                                            |
| c12 | strings             | str_join_build, split_parse, format_pad                                  | str / str/join / apply str building; split on regex and parse-long; format                    | LIN string builder for single-use concatenation; split without regex for one-char patterns  | **none**                                      |
| c13 | Rosetta numeric     | nbody, spectral_norm, mandelbrot, sieve, collatz, fannkuch, binary_trees | maps of doubles; mapv over ranges; double loops; set disj; long loops; vector flips; trees    | number unboxing in loops; SBV (fannkuch's reduce tuple); ZH (sieve's set); PAR (mandelbrot) | partial: sbv, zh, par                         |
| c14 | Rosetta text        | word_freq, anagrams, levenshtein                                         | regex split + frequencies; group-by on sorted letters; DP rows built with conj                | FL; ZH frequencies / group-by; LIN for the DP row vector                                    | partial: zh                                   |
| c15 | lazy-seq pipelines  | lazy_primes, fib_lazy, seq_combinators                                   | self-referential lazy-seq; iterate over a pair; interleave / cycle / partition / mapcat       | deforestation of iterate / take / map chains (F1 over infinite sources); SBV for the pair   | **none** (par only where it ends in a reduce) |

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

## Baseline (2026-11-24, builder a1e26109 = CP18 on claude/zealous-lamport-t99phl)

See `bench/museum/SCOREBOARD.md`. The box was loaded (load1 3.6–8), so every timing there is marked `~` and is
informational. The allocation counts and hashes are the baseline.

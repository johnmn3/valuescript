## 2026-11-15 — the race lane (branch `claude/fermi-race-4xc6x4`, base `1669cc96c8`), times ET read from this box's clock

**5:50 PM — PAIR 7 LANDED HERE** (the staged batch of `pair7/`, every applier rc 0, the four source hashes equal to
the Mac's; job C3: link 538 s, land 341 s). Builder `5e80a2b4da5ee9d9`, core `d1c7e09b9f3a8fbf`, kernel
`2a4912a5e198658c` (pair 6's). SPEED-GATE 7.54 s against 8.06 s, ratio 0.94, PASS; unresolved callees CLEAN.

**5:52–5:55 PM — first look at pair 7** (`race/pair7-first-look.log`; main's vanilla, 500,000 rows, answers cfast's
`b8bc86228a959bc4` on every row):

|                               | pair 6 (the entry above) | pair 7                                                         |
| ----------------------------- | ------------------------ | -------------------------------------------------------------- |
| wall, 1 worker                | 5.2–5.7 s                | 17.6 s (fold-ms 16,594; slurp-ms 3, split-ms 0)                |
| wall, 4 workers               | 3.3–4.8 s                | 13.9 s (fold-ms 13,509)                                        |
| the fold walk off (`VS_F6=0`) | —                        | 17.6 s · 14.6 s                                                |
| edge probe                    | 64 / 64                  | RUN-TRIP form 11: `Don't know how to create ISeq from: object` |
| fold_site_test                | 30 / 30                  | 30 / 30                                                        |
| fold_par_test                 | —                        | 67 passed, 1 failed: `FAIL: (pos? 0)`                          |

Three reds, each root-caused (two independent readers a red, workflow `pair7-red-triage`):

1. **vanilla 4× slower.** SLURP makes `(slurp f)` a deferred text and its split-lines a file-range; ROW v1 does not fire
   on vanilla (`f6-row-single-use?` refuses a unit whose chunk fn names its parameter `lines`: `f6-apar-uses` answers
   -1 for a binder of the name), so the written fold walks the file-range, whose every `first` / seq step re-reads and
   re-splits the whole file (`" vs-file-range-first"` → `fr-materialise-lines`, core.vs).
2. **`(vec (str/split-lines (slurp f)))` throws** (the edge probe's form 11): a file-range has no arm in `vec`; a
   deferred text none in `println`, `subs`, `index-of`, n-ary `str` (read from core.vs; the probe is the execution).
3. **fold_par's `(pos? 0)`** is fold_par_test.vs:273, the fifth hinted reduce of `s2-hints-and-the-lattice`:
   `f6-pb-subst` fuses only the FIRST hinted source reduce of a root form (`f6-find-hinted-reduce` +
   `f6-subst-first`). Not pair 7's: the same probe prints `alone 0 1` / `second 0 0` on pair 6. Also read, never
   reached by a test: HINTS' Route U emits `(vs.core/split x)` with one argument of two.

**6:07–6:21 PM — the streamed row fold, by hand, on pair 7** (`race/proto/vanilla_v2b.vs` = main's vanilla with the
site replaced by what the compiler is to emit; helpers `race/rowdefer/row2_helpers.vs`; `race/hand-v2b.log`). The
file is never one string and no line is made: the lines' bytes are cut into 2·W byte ranges aligned to line starts,
each unit `wasi/pread!`s its range block by block into its own window and folds the rows in place (bench_stream's
loop, plus a whole-row check: the `;` before any `\n`, then sign / one or two digits / point / digit / `\n` tested on
the word after the `;` before it is used — any other byte answers nil and the site runs as written), the tables are
merged in unit order with new stations appended in first-seen order, one map is built. Three rounds, every answer
cfast's (`b8bc86228a959bc4`, `e1037b4a65aad44a`):

| rows · workers | hand program: wall (fold-ms) | bench_stream: wall (workers-ms) | cfast wall    |
| -------------- | ---------------------------- | ------------------------------- | ------------- |
| 500k · 1       | 0.27–0.31 s (44–49)          | 0.24–0.27 s (34–44)             | 0.014–0.025 s |
| 500k · 4       | 0.26–0.28 s (33–38)          | 0.23–0.28 s (19–24)             | 0.014–0.016 s |
| 5M · 1         | 0.57–0.61 s (333–372)        | 0.49–0.53 s (293–323)           | 0.10–0.11 s   |
| 5M · 4         | 0.38–0.41 s (121–161)        | 0.32–0.37 s (106–138)           | 0.04–0.05 s   |

Measured pieces of the fixed cost (407 stations): the final map 7–9 ms (a 4-vector 4.5–5.5 µs, `mmap/bytes` 1.4 µs,
`assoc!` 12 µs each); the program's own format phase 55–65 ms; process start to first form about 0.17 s. A window's
clear loop written with untyped arithmetic cost 5.0 ms for 4,096 slots and 0.19 ms typed (`map_probe.vs`). Maps of at
most 8 keys keep insertion order and larger ones do not depend on it (`map_probe.vs`), so the merged table's
first-seen order builds the map the written merges build.

**6:33 PM — PAIR 8's build started** (job B1; change list frozen before it): analyzer.vs = pair 6's + HINTS +
`race/rowdefer` (analyzer `37102b6ba1d1258c`), every other source as pair 7 landed it. The splice
(`race/rowdefer/apply_rowdefer.py`): ROW v2 + DEFER (`analyzer_rowdefer.vs`: a deferred value is made only by a
top-level `(def T (slurp X))` and the `(def L (split-lines T))` that names it once, read only by the row site, and
forced to its string / vector before any other root form that may read it; the site is rewritten where it stands to
the streamed fold, the site as written its fallback); `f6-pb-subst` fuses every hinted source reduce of a root form;
Route U off unless `VS_F6_ROUTE_U=1` and its emission corrected. SLURP / LITERAL / ROW v1 are not applied.
`file_range_test.vs`: the mechanism rows ask core's deferred entry (`vs.core/prog--slurp--1`) instead of a program's
`slurp`; new rows pin that a program's slurp answers a string, its split-lines a vector, and a deferred def read later
is read as its value (`apply_frtest.py`).

**6:36–6:39 PM — two stops on the way to pair 8, both charged to this lane.** (1) Build B1's mint compiled the new
analyzer clean (`SERIAL src/vs/analyzer.vs: rc 0 · wall 151.1s · E rows 0`) and the records check then read
`stale 1060`: the seed had the whole `vs.analyzer` records directory removed (to keep the 17 definitions ROW v1's
removal left from lingering), and the provenance rule needs the file's unchanged records to show the minter
reproduces the builder of record. The seed now drops only the definitions the source no longer holds
(`race/scripts/seed-prune.py`); 3 minutes. (2) The box was restarted at about 6:38 PM (cause: don't know); it stopped
build B2 one minute into its mint, the edge run and the review workflow. The disk kept everything; all three were
started again at 6:39 (build B3: mint 168 s, E rows 0, `stale 0 · doubled 0`; link 302 s, `byform VALID` `a9f2dd31fc4116a8`).

**6:41–6:45 PM — why the row loop costs 65 ns a row, measured in the compiled wasm** (`wasm-objdump -d`, the hand
program's `__row-scan` and bench_stream's `scan-rows` on pair 7): both loops call `leg:r.so` at the loop head and
`leg:r.sc` at every `recur` — a scope opened and closed on every one of the 3–4 iterations a row takes. The compiler's
own report names the cause (`VS_RUNG=why`): `SCOPE-OPEN fn/4 loop first-impure=call:vs.core/rt-lng-bits` — an integer
literal of 2^31 or more inside the loop lowers to a `vs.core/rt-lng-bits` call, which is impure for the scope-elision
proof (`w5-sc-pure?`, jit_wasm.vs), and one impure node opens the scope for the whole loop. My loop held three
(`0xFFFFFFFF` twice, two masks); bench_stream's holds 42 `rt-lng-bits` and 165 `box-i32` call sites. With every such
literal bound outside the loop from parts below 2^31, and the one boolean-valued test rewritten as nested ifs, the
loop compiles with no call inside it (`race/scope/scope2.vs`: `r.so 1 · r.sc 1`, both the fn body's own, none in the
loop; no SCOPE-OPEN line). The hand program with that loop (`race/proto/vanilla_v2d.vs`, helpers
`row2_helpers_c.vs`) answers cfast's hashes at 500k and 5M, 1 and 4 workers; its timing waits for an idle box (the
link held load1 at 3.1).

**6:39–6:47 PM — the edge inputs through the hand program against stock vanilla** (`race/xedge-hand-v2b.log`): 28
files × chunk 1, 2, 250000 × 1 and 4 workers = 168 runs, 167 the same exit code and answer hash. The 168th
(`x19_40000_names`, chunk 2, 4 workers) fails in both: stock passes the script's 30 s cap; the hand program's table
refuses 40,000 names at both sizes, the site runs as written, and the written form runs out of slab in its own sort
after 37 s (`out of memory: no memory left in the slab`).

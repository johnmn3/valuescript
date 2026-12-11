# Type system, unit 0 — the baselines (2026-12-11)

Unit 0 of `docs/type-system/PLAN.md` §8: the scoreboard and pipeline rows on the current pair, the census of
which shape passes fire, and the language subset the model (unit 6) must cover. Everything here was measured at main
73cc31ba0f2 on a linux-x86_64 box (the dev branch at 0333240395f carries only this receipt and the restored benches).

## 1. Static census over the records tree

The call graph comes from `records/` (19,432 records, 142,761 caller → callee edges), with each record's callee list
read with `awk -F'\t'`.

| file | what it counts |
|---|---|
| `census-core-public-callees.txt` | the 270 public `vs.core` entries the corpus calls, by the number of calling records (2,222 distinct `vs.core` callees in all). Top: `seq` 160, `first` 110, `string?` 109, `next` 106 |
| `census-bare-leaves-top400.txt` | the 400 most-called runtime leaves (`values-equal` 3,299, `lookup-value` 2,408, `str` 1,359, `throw-error` 1,296, `deref` 1,259, …) |
| `census-host-names.txt` | the 104 host-bound names a record calls directly (`System/getenv` 81, `System/currentTimeMillis` 57, `Thread/sleep` 18, the `wasi/*` names, …), named directly by 322 records |
| `census-source-shapes.txt` | the shapes the shape passes and unit 5 target, counted in the sources (opportunities, not firings) |

**The subset unit 6 has to model** (the special forms by records that use them): `let` 221, `.` 210, `fn` 187,
`if` 173, `do` 119, `loop` 92, `quote` 86, `recur` 78, `def` 65, plus the core entries above. That is the "VsM subset
the corpus needs" that §8 row 0 asks for. The model's cost is now the size of these two lists, no longer unknown.

**How far each capability reaches** (transitive callers over the edges, the input to unit 4):

| capability | records that reach it | namespaces |
|---|---|---|
| `System/getenv` | 939 | 12 |
| clocks | 2,977 | 98 |
| sleep | 2,950 | 98 |
| wasi filesystem | 2,946 | 96 |

So a capability ceiling checked only at a direct host call would miss most of the code that can reach one. The
summaries have to be transitive (unit 4's per-SCC rows).

## 2. Shape-pass firings in the shipped records

Counted from the names the passes leave in the records: 9 `__zhcap` records, 4 `__zhsp-*` records over 2 definitions
(both in `eve.net.ed25519`), 11 `__line-fold` records, and the `lzxf` lowering in core. Sources hold far more
opportunities (`census-source-shapes.txt`: `reduce` 725 in src/vs, `loop` 4,139, `let-atom` 25, `->>` 13), so the
passes fire on a small fraction of what they could reach. That gap is what units 2 and 5 are for.

**Not measured: firings on the test suite.** Only four passes have a trace switch (ESC, F5, PAR, ROW). A uniform
firing trace for every pass is the first item of unit 1 (`docs/type-system/U1-types-as-facts.md`), and the
test-suite firing census runs once that trace exists.

## 3. The scoreboard

`bin/vs bench` (the pack's front), 10:36–10:46 AM ET, tree 898c6c767f93 (main plus docs only; the shipped pair, builder
53e611a8919c290b), Intel Xeon 2.10 GHz, 4 cores; VS at n = 100,000 × 3, JVM (OpenJDK 21.0.13.1) at n = 1,000,000 × 3.
All 34 rows agree with the JVM. The full table is in `scoreboard.log`. The rows unit 1–5 aim at:

| row | VS ns | ÷ JVM | unit |
|---|---|---|---|
| multimethod-call | 303.0 | ×13.1 | 2 (dispatch on a proven type) |
| kw-lookup | 82.4 | ×11.1 | 2 |
| vec-conj | 378.6 | ×10.7 | 3 (in place when owned) |
| record-field | 50.5 | ×9.7 | 2 |
| map-assoc | 1,025.6 | ×8.9 | 3 |
| map-get-int | 176.7 | ×6.4 | 2 |
| str-concat | 378.7 | ×5.5 | 3 |
| vec-assoc | 360.9 | ×4.6 | 3 |
| vec-nth | 41.3 | ×3.6 | 2 |
| vec-reduce | 12.8 | ×2.1 | 5 |
| stored-map2 / stored-record / stored-vec2 | 2,732 / 1,780 / 2,088 | ×88 / ×84 / ×72 | 3 (beside the headline) |

Rows at or under the JVM (pins for no regression): double-add ×0.970, closure-call ×0.038, protocol-mono ×0.131,
lazy-map-reduce ×0.071, and the never-build rows alloc-vec2 / alloc-map2 / record-new at ×0.002.

The 12-07 board (`docs/receipts/scoreboard-2026-12-07.txt`) read vec-nth 99.7 ns and protocol-mono 313 ns; today's
41.3 and 0.697 are on a different machine and pair, so they set the baseline and are not a delta of this work.

`--out docs/receipts/…/scoreboard.tsv` failed ("No such file or directory", rc 1) after the table printed: the board
does not resolve a relative `--out` against the caller's directory. Listed in §5.

## 4. The pipeline rows

`bin/vs run test/perf/pipelines/xf_bench{,2,3}.vs`, one after another, 10:47–10:54 AM ET, same tree and box as §3;
one run per row (`ms` wall, `alloc` bytes the run allocated; the full rows are in `pipelines.log`). These are the
rows unit 5 is graded on: a fused pipeline's allocation should be its sink's (plus what its stage fns build).

**Already fused today** (F1, and the never-build paths): `loop`, `transduce`, `eduction`, `sequence`, `thread-last`,
`lazy-nested`, `mapcat-xf` and `take10` / `first-filter` run at 0–2 ms and about 5.5 KB at n = 10^6 (whole run).

**The gap, n = 10^6 unless noted:**

| row | ms | bytes allocated | what the sink needs |
|---|---|---|---|
| `iterate-take-lazy` | 32,965 | 2,459,799,072 | a number |
| `iterate-take-xf` | 2,374 | 61,897,696 | a number |
| `hold-head` | 5,115 | 352,333,056 | a number |
| `thread-last-nofuse` | 5,023 | 336,336,320 | a number |
| `seq-walk` | 3,920 | 278,530,912 | a number |
| `vec-lazy` (xf_bench) | 2,995 | 261,487,808 | a 500,000-element vector |
| `filterv-mapv` | 1,038 | 152,858,672 | a 500,000-element vector |
| `into-xf` | 420 | 68,155,216 | a 500,000-element vector |
| `reduce-eager-vec` | 1,030 | 148,242,896 | a number |
| `count-sequence` | 3,240 | 208,884,592 | a number |
| `partition-all-lazy` / `-xf` | 5,131 / 2,111 | 510,763,040 / 196,847,168 | 10^6 small vectors (stage-built) |
| `map-transduce-vals` (n = 10^5) | 1,627 | 625,129,120 | a number |
| `map-reduce-entries` (n = 10^5) | 249 | 127,340,480 | a number |
| `map-reduce-kv` (n = 10^5) | 103 | 11,519,808 | a number |
| `cat-xf` (n = 10^5) | 842 | 157,733,248 | a number |
| `lz-nats-take-reduce` (n = 10^5) | 2,949 | 261,399,296 | a number |

So the cases F1 already fuses are at the floor, and the rest allocate between about 60 and 6,300 bytes per element (`iterate-take-lazy` 2,460) for a
sink that is often a number. The map rows show the entry path (`map-transduce-vals`, 6.25 KB an entry) against the
cursor (`map-reduce-kv`, 115 B an entry).

## 5. Defects found while measuring

- **`vs bench --out <relative path>` fails after the run** with "No such file or directory": the path is not resolved
  against the caller's working directory, so the rows file is lost (the table still prints).
- **`vs bench --help` runs the bench instead of printing help.** Two attempts piped to `head` had to be stopped.
- **A box that pulled across a front change kept its old front.** The installed front here was stamped 1552372a (the
  branch before its fast-forward to main), and `vs bench` failed with "unknown verb 'bench'". That is the explicit-upgrade
  rule working as written (`aot/vs.c` "UPGRADES ARE EXPLICIT"). But the pack carries a current front, and
  `pack_front_install` only runs when no front is cached. So a user who pulls runs the old front until `vs upgrade`,
  even though the pack's front would serve with no compile. Moving the old front aside installed the pack's front at
  once ("the front is this engine pack's own"). The fix belongs to the launcher: adopt the pack's front over a stale
  cached one when the pack's front matches the tree.

## 6. The two number models, side by side

`numbers_bench.vs` (in this folder) run twice with `bin/vs run`, 4:10 PM ET, same tree and box: once as written (a user
namespace, Clojure's numbers), once with the marker added to its `ns` form (the second model; that copy is not
committed, so no tracked file carries the marker). 10^7 iterations a row after a 1,000-iteration warm-up, one run each
(`numbers.log`):

| row | Clojure model | marked model | ratio |
|---|---|---|---|
| add-long | 4 ms (0.4 ns an op) | 54 ms | ×13.5 |
| mul-long | 1 ms | 58 ms | ×58 |
| add-dbl | 8 ms | 55 ms | ×6.9 |
| div-int (`quot`) | 51 ms | 6,154 ms (615 ns an op) | ×121 |
| eq-num (`=`) | 3 ms | 3,901 ms (390 ns an op) | ×1,300 |
| bits | 2 ms | 57 ms | ×28.5 |

The answers agree except one: the marked model prints add-dbl's `5000000.0` as `5000000`. The compiler and the
toolchain are written in the marked model (all thirteen corpus files), so the compiler runs on the slow column.

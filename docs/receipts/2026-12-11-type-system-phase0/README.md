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

## 7. Unit 5, step 0 — the sink alone, the red tests, the hand shapes

Step 0 of `docs/type-system/U5-fused-pipelines.md` §3, measured Fri 2026-12-11, 5:49–6:14 PM ET, on the shipped pair of
main `118cc688a50` (linux-x86_64, 4 cores; §4 above is main `73cc31ba0f2` on another box: the bytes agree, the times
do not, so read a delta inside one table). The raw rows of every command are `u5-step0-rows.txt`; the expected delta
per row is the spec's §5.1.

**The sink alone** — new rows in `test/perf/pipelines/xf_bench{,2,3}.vs`: the outputs of the `into-xf` row pushed
into one builder (or one transient) and sealed once, with no source carrier, no stage and no reducing fn. n = 10^6,
500,000 outputs:

| row | ms | bytes allocated | is |
|---|---|---|---|
| `loop` | 0 | 3,104 | the floor of a scalar sink |
| `sink-alone` | 182 | 68,151,984 | the vector sink, grown (136 B an output) |
| `sink-alone-sized` | 161 | 66,574,400 | the vector sink, sized up front (133 B an output) |
| `sink-alone-transient` | 186 | 68,152,560 | the same as a transient |
| `vec-loop` | 206 | 29,906,016 | a vector walked by hand, `(long (nth v i))` |
| `vec-sink-alone` / `-sized` | 393 / 374 | 96,494,272 / 96,477,280 | that walk into the builder |

A hand walk of a vector is not the floor of a vector source on this pair: `vec-transduce`, the fused fold of the same
elements, runs in 12 ms and 81,552 B. So a vector row's allocation bar is `sink-alone`'s and `vec-sink-alone` is only
its time bar. Sizing the builder saves 1,577,584 B of 68.2 MB (2.3 %) and 21 ms.

**The pipeline rows at main `118cc688a50`**, n = 10^6 unless noted (`bin/vs run` of each bench, one after another):

| row | ms | bytes | row | ms | bytes |
|---|---|---|---|---|---|
| `transduce` | 1 | 5,664 | `reduce-range` | 1,248 | 281,680 |
| `eduction` | 1 | 5,792 | `reduce-eager-vec` | 824 | 148,242,896 |
| `sequence` | 1 | 5,696 | `count-sequence` | 2,431 | 208,884,592 |
| `thread-last` | 1 | 5,952 | `count-lazy` | 7 | 85,392 |
| `lazy-nested` | 2 | 5,952 | `transduce-fn` | 329 | 30,954,368 |
| `into-xf` | 232 | 68,155,216 | `into-transient` | 224 | 68,155,216 |
| `filterv-mapv` | 775 | 154,409,120 | `transduce-user-xf` | 1,171 | 92,730,368 |
| `vec-lazy` (xf_bench) | 2,217 | 261,487,808 | `vec-into-xf` | 896 | 68,156,304 |
| `thread-last-nofuse` | 3,490 | 336,336,320 | `vec-sequence-twice` | 2,343 | 162,805,664 |
| `seq-walk` | 2,741 | 278,530,912 | `vec-reduce-plain` | 17 | 286,480 |
| `hold-head` | 3,736 | 352,333,056 | `vec-lazy` (xf_bench3) | 15 | 79,856 |
| `iterate-take-xf` | 1,528 | 61,897,696 | `mapcat-xf` | 1 | 5,504 |
| `iterate-take-lazy` | 19,937 | 2,459,799,072 | `partition-all-lazy` / `-xf` | 3,483 / 1,522 | 510,763,040 / 196,847,168 |
| `map-reduce-kv` (10^5) | 75 | 11,519,808 | `str-lazy-count` (10^5) | 171 | 15,047,216 |
| `map-reduce-entries` (10^5) | 208 | 127,340,480 | `str-transduce-count` (10^5) | 268 | 19,774,464 |
| `map-transduce-vals` (10^5) | 1,167 | 625,129,120 | `cat-xf` (10^5) | 616 | 157,733,248 |
| `map-lazy-vals` (10^5) | 1,090 | 625,119,264 | `lz-nats-take-reduce` (10^5) | 2,285 | 261,399,296 |

`into-xf` is already within 3,232 B of `sink-alone` (and `into-transient` within 2,656 B of `sink-alone-transient`):
F1's `into` allocates its sink and a constant. The early-exit rows over a 10^8 range (`take10-*`, `first-filter-*`)
are 0 ms and 5,408–5,792 B.

**The red tests before any unit 5 code**: `VS_TEST_DIR=$PWD/test/xfail/type-system/u5 bin/vs test -v`, 6:01 PM ET, wall
281 s, exit 1, `VS-TEST: files=5 pass=0 fail=4 walled=1`:

| file | result |
|---|---|
| `u5_certificate_test.vs` | walled: compile rc 75, `Unable to resolve symbol: pipeline-explain in this context` |
| `u5_early_exit_test.vs` | 8 passed, 8 failed |
| `u5_legality_test.vs` | 119 passed, 2 failed |
| `u5_map_entries_test.vs` | 8 passed, 4 failed |
| `u5_sink_only_test.vs` | 18 passed, 11 failed |

**The hand shapes** — `u5-hand-shapes.vs`: each early-exit site of `u5_early_exit_test.vs` and four bench sites as
written (`e-`, `w-`), beside the loop unit 5's step 3 emits for it, written by hand (`h-`); every pair answers the
same. Allocation counts are blocks for one call (`vs.core/start-alloc-tracking`).

| site, as written | allocations (as written) | the counter loop by hand |
|---|---|---|
| `(transduce (comp (map inc) (take 5)) + 0 (range n))`, n = 10^4 / 10^8 | 26 / 30 | 7 / 7 |
| `(reduce + 0 (take-while #(< % 10) (map inc (range n))))`, 10^4 / 10^8 | 25 / 30 | 7 / 7 |
| `(reduce (fn [a x] (if (> x 40) (reduced a) (+ a x))) 0 (map inc (range n)))`, 10^4 / 10^8 | 31 / 36 | 12 / 12 |
| `(first (filter #(> % 1000) (map inc (range n))))`, 10^4 / 10^7 | 31 / 36 | 12 / 12 |
| `(transduce (comp (map inc) (take n)) + 0 (iterate inc 0))`, n = 5 / 50 | 55 / 52 | 7 / 7 |
| `(reduce + 0 (filter even? (map inc (range n))))`, n = 10^6 | 39, 1 ms | 9, 0 ms |
| `(reduce + 0 (range n))`, n = 10^6 | 702, 1,673 ms | 9, 0 ms |
| `(transduce (take n) + 0 (iterate inc 0))`, n = 10^6 | 1,934,145, 1,411 ms | 9, 0 ms |
| `(reduce + 0 (take n (iterate inc 0)))`, n = 10^5 | 3,703,071, 1,796 ms | the loop of the row above |

The 7, 9 and 12 do not grow with n: they are each call's constant, not examined further (the two sites whose reducing
fn stops by `reduced` cost 5 more than the others; the spec's step 6 is where the reduced frame goes). One trap the hand
shapes found: a take bound read from a `let` temp boxes the loop's counter every element (`h-iter-xf`, 934,474
allocations and 177 ms at n = 10^6), while the same loop with the bound read in place allocates 9. The emitter writes
a bound that is a symbol in place and binds any other bound form to a temp (`macros.vs` `auto-walk-fold`, the `views`
loop), so `(take (f n))` over a counter still boxes; the range arm spells its own bounds `(long …)` for this reason.

**A defect found while checking** (not fixed here): `scripts/corpus-emit <file>` reads `DIED` for every corpus file
that holds a `declare`. On the unedited `jit/wasm_numtype.vs` at main `118cc688a50`, 6:40 PM ET:
`scripts/corpus-emit jit/wasm_numtype.vs` → `DIED forms=50/51 … died in emit at form 1 (declare infer-call, line 57)
(rc 0 with 1 forms unreported)`, exit 1; the compile itself ended rc 0 with a `V` row for each of the other 50 forms.
The compile verb writes no `V` row for a `declare`, and the tool's rule is one `V` row a form read. Which of the two
is wrong is the builder's contract to say, so it is left for the coordinator: either the verb writes the row (a
corpus change, a landing) or the tool stops counting a `declare`. Until then a per-file check is read from its counts
(forms emitted = forms read − the file's `declare`s, `x=0`, `gaps=0`), not from its verdict word.

**The tests added with steps 1 and 3**, on the same shipped pair (raw rows: `u5-step0-rows.txt`):

| file | command, time | result before any unit 5 code |
|---|---|---|
| `u5_sources_test.vs`, `u5_sources_certificate_test.vs` | `VS_TEST_DIR=$PWD/test/xfail/type-system/u5 bin/vs test -v u5_sources`, 6:50 PM ET, wall 103 s, exit 1 | `u5_sources_test.vs` 222 passed, 2 failed; `u5_sources_certificate_test.vs` walled (`X 2 0 801 Unable to resolve symbol: pipeline-explain in this context`); `VS-TEST: files=2 pass=0 fail=1 walled=1` |
| `u5_take_count_test.vs` | `VS_TEST_DIR=$PWD/test/xfail/type-system/u5 bin/vs test -v u5_take_count`, 7:00 PM ET, wall 36 s, exit 1 | 23 passed, 16 failed; `VS-TEST: files=1 pass=0 fail=1 walled=0` |

`vs test -v` prints no assertion, so the values were read with `bin/vs run u5-take-probe.vs` (6:52 PM ET, wall 98 s,
exit 0). The two failures of `u5_sources_test.vs` are its cost rows: `(reduce + 0 (range n))` allocates 757 blocks
for n = 1,000 and 704 for 3,000,000, and `(reduce + 0 (take n (iterate inc 0)))` 214 for n = 5 and 1,788 for 50.
`(transduce (comp (map inc) (take n)) + 0 (iterate inc 0))` allocates 52 for both. `g`'s call counts and the order of
`g`, the stage and the reducing fn already equal JVM Clojure's on this pair.

**A defect found while pinning the sources, fixed on the branch** (the spec's §8 has the fix): a fused take
TRANSDUCER whose count is 0 or less runs the stage in front of it no times; Clojure's reads one element, so that
stage runs once. Tree: main `118cc688a50`, the shipped pair, a fresh scratch program. `[value, calls of the map
stage]` over `[1 2 3]`:

| site | fused | under `no-fuse` (Clojure's answer) |
|---|---|---|
| `(transduce (comp (map counting) (take 0)) + 0 v)` | `[0 0]` | `[0 1]` |
| the same, `(take n)`, n = 0 | `[0 0]` | `[0 1]` |
| n = −1 | `[0 0]` | `[0 1]` |
| n = 2 | `[3 2]` | `[3 2]` |
| `(into [] (comp (map counting) (take n)) v)`, n = 0 | `[[] 0]` | `[[] 1]` |

The 16 failures of `u5_take_count_test.vs` are these sites and their kin (a filter in front, a reduced eduction, the
three-argument transduce, a count that is a call, two takes, a written range). Its two iterate rows pass today only
because the plain-source gate keeps a take over an iterate out of F1.

**Where the expected values come from: the JVM.** Operator, 2026-12-11, verbatim: "The expected values came from
Babashka, not the JVM. Clojure on the JVM is the reference, so they re-check those rows with the JVM before the tests
move to green." The two test files that hold expected values run as they are on JVM Clojure — `no-fuse` is the
identity there, and the two `vs.core` allocation-tracking calls are stubs — with one command, from the repository
root (any Clojure jar on the class path; here the Clojure CLI's own, which needs no download):

```bash
java -cp /usr/local/lib/clojure/libexec/clojure-tools-1.12.0.1530.jar clojure.main -e "(in-ns 'clojure.core) (defmacro no-fuse [x] x) (create-ns 'vs.core) (intern 'vs.core 'start-alloc-tracking (fn [] nil)) (intern 'vs.core 'stop-alloc-tracking (fn [] [])) (in-ns 'user) (require 'clojure.test) (println (clojure-version) (System/getProperty \"java.version\")) (load-file \"test/xfail/type-system/u5/u5_take_count_test.vs\") (load-file \"test/xfail/type-system/u5/u5_sources_test.vs\") (clojure.test/run-tests 'u5-take-count-test 'u5-sources-test)"
```

Run here once, 7:47 PM ET: Clojure 1.12.0 on Java 21.0.13.1, `Ran 7 tests containing 263 assertions. 0 failures,
0 errors.`, exit 0. What that run does and does not show: `u5_take_count_test.vs`'s 39 assertions each hold a written
expected value, so all 39 are checked against the JVM; of `u5_sources_test.vs`'s 224, only the 6 of
`g-runs-as-often-as-iterate-runs-it` hold one — a site and its `no-fuse` twin are the same form on the JVM, and the
allocation counts are `vs.core`'s. That run is this branch's; the re-check before the tests move to green is the
coordinator's, with the same command.

Before the JVM run the same values were printed by a small Clojure program (its text and both outputs are the last
blocks of `u5-step0-rows.txt`; a record there, not a source file of this tree): Babashka 1.13.231 (`bb check.clj`,
clojure.core 1.12.8 under SCI, 7:04 PM ET) and then JVM Clojure 1.12.0 (7:46 PM ET) print the same lines. The first
JVM attempt, `clojure -M check.clj`, could not fetch `org.clojure/clojure` 1.12.0 (Maven Central answered 429,
7:03 PM ET); the CLI's bundled jar needs no fetch.

**How a compiler switch reaches a compile, measured** (found while building the instrument below; the shipped pair
of main `118cc688a50`, 2026-12-11 7:53–8:06 PM ET, 4 cores, the runs one after another). The switch is `VS_PAR=0`,
which turns the split off. The probe `p.vs` is one site, `(reduce (fn [a x] (if (>= x k) (reduced a) (+ a x))) 0
(map work v))` over 4,000 elements with k = 0, `work` 2,000 steps of arithmetic an element: split, the engine runs
slices before F stops (about a second); not split, one element.

| | command | what was read | the switch |
| --- | --- | --- | --- |
| A | `bin/vs run --max-threads 4 p.vs` | the site 1,050 ms | (not set) split |
| B | `VS_PAR=0 bin/vs run --max-threads 4 p.vs` — the same file again | 1,232 ms | not read |
| C | `VS_PAR=0 VS_RUN_SESSION=0 bin/vs run --max-threads 4 p.vs` — the same file | 1,136 ms | not read |
| D | `VS_PAR=0 bin/vs run --max-threads 4 q/p.vs` — a copy at a path no run had used | 1 ms | read |
| E | `VS_PAR=0 bin/vs run --max-threads 4 <a copy of par_stop_bench.vs's first version at a path no run had used>` | `stop-at` k = 0, n = 8,000: 2,024 ms, against 2,597 ms without the switch | not read |
| F | `VS_COMPILE_CACHE=0 VS_COMPILE_VALIDATE=0 bin/vs compile a/p.vs -o a/p.wasm`, and the same with `VS_PAR=0` over `b/p.vs` | two modules of 2,192,532 bytes, sha256 `dcd922aa…eec034` both | not read |

- B, read from the source: a `vs run` keeps a file's definitions as records under
  `<cache>/vs/run-records/<image key>/<the file's path>` and reuses each while its span and its dependencies stand
  (`src/vs/main/run.vs` THE INCREMENTAL RUN, :49-57 and :116-117). The key names the image, not the compiler's
  switches, so a switch set on a later run of the same file reaches its top-level forms only.
- D is the one run that read it: the first run of a file with no library in front of it, at a path with no records,
  whose definitions a harvest session compiles one by one.
- C, E and F are whole compiles. E's file requires `vs.memstat`, and THE INCREMENTAL RUN does not serve a program
  that composes a library in front of it (`run.vs` :102-109): after the runs the records directory held `p.vs` and
  `q/p.vs` and neither copy of the bench. Why a whole compile does not read the switch is not established here.
  Unit 8 reads it as the `--env` list the front hands the builder (`build.vs` `guest-env-args`, which does not name
  `VS_PAR`: U8 §1.1 and test TS-U8.10, "NOT VERIFIED by a run" there); C, E and F are the runs that show it.
- **These are the coordinator's front defect (c).** Coordinator, 2026-12-11, verbatim: "The front defects you found
  are the coordinator's, recorded with your commands: (a) the incremental run initializing a `def` before an earlier
  top-level form, (b) a top-level `let` printed twice, (c) VS_PAR=0 reaching the compile in 1 of 5 runs, with `vs
  compile` writing identical modules with and without it. (c) means the switch is not in the compile key. Don't work
  around them. For before/after comparisons, use whole compiles with the switch named, and say so in the receipt." So
  (c) is neither fixed nor worked around on this branch. Unit 5's before and after rows are whole compiles with the
  switch named: the three pipeline benches require `vs.memstat`, so `VS_PIPE=0 bin/vs run
  test/perf/pipelines/xf_bench.vs` and `VS_PIPE=0 vs compile test/perf/pipelines/xf_bench.vs -o …` are whole compiles
  (the spec's §5 has the lines). Each A/B also compares its two modules with `cmp`, and a byte-equal pair is reported
  as a comparison that measured nothing; row F is such a pair. The instrument below needs no switch: it holds both
  policies in one compile.

**What four workers give a full pass on this pair, by stage** (found while building the instrument below; the
shipped pair, 4 cores, 2026-12-11 8:21–8:31 PM ET, one run at a time). One thread is a site over a list, which the
engine's run-time test sends down the site's one-thread arm; split is the same site over a vector. The cores are the
CPU the process tree used over the row, sampled every 0.25 s by a local script (`/proc`, not part of the tree). Raw
rows and the probe files: `u5-step0-rows.txt`.

| stage, an element | elements | one thread: ms | split: ms | cores, split |
| --- | ---: | ---: | ---: | ---: |
| 2,000 steps of boxed integer arithmetic (the instrument's first stage) | 1,000 | 945 | 939 | 3.70 |
| the same, `vs.memstat`'s tracking armed (two laps) | 1,000 | 1,020 · 976 | 1,421 · 1,061 | 3.77 · 3.62 |
| 400 short strings (the instrument's stage) | 4,000 | 1,271 | 784 | 3.90 |
| the same, the tracking armed (two laps) | 4,000 | 1,354 · 1,358 | 1,175 · 1,015 | 3.43 · 3.86 |

- These four rows are one whole compile (`m.vs`, which requires `vs.memstat`). Boxed arithmetic keeps four cores busy
  and gains nothing, armed or not; why is not established here (it is the boxed path, unit 2's subject; the
  scoreboard's §8 reads the same on its vector rows). Strings gain 1.62× unarmed and 1.15–1.34× armed. The two
  probes before it lapped every row and read the same: boxed arithmetic over 2,000 elements 2,116 · 2,137 ms on one
  thread against 2,305 · 2,714 split; 400 strings over 2,000 elements 677 · 688 against 679 · 682.
- A list's own walk, from a probe that ran through THE INCREMENTAL RUN (`c.vs`, no library): one five-part string an
  element over 400,000 elements read 930 ms over a list, 564 ms split (3.14 cores) and 476 ms over the vector by a
  loop of the program's own on one thread, so the walk is about 1.1 µs an element: a third of one percent of the
  string stage's ~320 µs.
- So the instrument builds strings and laps nothing. Its first version (boxed arithmetic, every row lapped; 8:14–8:18
  PM ET, raw rows) could show what a split costs a stop and never what the policy gives up: at n = 4,000 its control
  read 4,418 ms split against 3,816 on one thread.

**The early-stop split, read on the shipped pair** (the spec's §8, PAR; `test/perf/pipelines/par_stop_bench.vs`).
Operator, 2026-12-11, verbatim: "The changed parallel policy (a reducing fn that uses `reduced` is no longer handed to
the parallel engine) must be measured on their pair, not argued." So these are not the verdict: they are one box's
rows on a pair that holds no unit 5 code, taken to check the instrument and to say what to expect.

`bin/vs run --max-threads 4 test/perf/pipelines/par_stop_bench.vs` under the CPU sampler, main `118cc688a50`, 4
cores, 2026-12-11 8:32 PM ET to 8:34 PM ET (wall 157 s, 69 s of it the compile), nothing else running, exit 0. On
this pair the as-written and `-split` rows are both the split; `-one` is the same site over a list, the site's own
one-thread arm. k is where the site stops. The `-one` rows ran first; a full pass (`settle`) followed every vector row
that can stop early.

n = 2,000, ms:

| site | k | as written, vector: ms | `-split`, F by name: ms | `-one`, list seed: ms |
| --- | ---: | ---: | ---: | ---: |
| `sum-all` (control) | – | 537 | – | 624 |
| `stop-at` | 0 | 126 | 138 | 0 |
| `stop-at` | 1,000 | 382 | 445 | 309 |
| `stop-at` | 2,000 | 610 | 583 | 628 |
| `first-at` | 0 | 141 | 146 | 0 |
| `first-at` | 1,000 | 399 | 485 | 316 |
| `first-at` | 2,000 | 683 | 573 | 623 |
| `some-at` | 0 | 127 | 132 | 0 |
| `some-at` | 1,000 | 382 | 427 | 311 |
| `some-at` | 2,000 | 539 | 531 | 622 |

n = 8,000, ms:

| site | k | as written, vector: ms | `-split`, F by name: ms | `-one`, list seed: ms |
| --- | ---: | ---: | ---: | ---: |
| `sum-all` (control) | – | 2,093 | – | 2,546 |
| `stop-at` | 0 | 547 | 601 | 0 |
| `stop-at` | 4,000 | 1,689 | 1,590 | 1,268 |
| `stop-at` | 8,000 | 2,484 | 2,372 | 2,458 |
| `first-at` | 0 | 572 | 457 | 0 |
| `first-at` | 4,000 | 1,249 | 1,296 | 1,231 |
| `first-at` | 8,000 | 1,802 | 2,212 | 2,429 |
| `some-at` | 0 | 566 | 433 | 0 |
| `some-at` | 4,000 | 1,637 | 1,532 | 1,224 |
| `some-at` | 8,000 | 2,054 | 2,098 | 2,463 |

- On this pair the as-written and `-split` rows are both the split, and they read alike at every k. A stop at the
  first element answers in 433–601 ms split and 0 ms on one thread; a stop in the middle, 1,249–1,689 ms split and
  1,224–1,268 ms on one thread; a site that never stops, 1,802–2,484 ms split and 2,429–2,463 ms on one thread. The
  control, `sum-all`, read 2,093 ms split against 2,546 ms on one thread, and the twelve `settle` passes, the same
  full pass split, 1,765–2,722 ms; every split row ran with 3.4 to 4.0 cores busy. So here a split full pass takes
  from 7 % more to 31 % less time than one thread, for four cores. The policy gives that up on a site that never stops
  (here from 1 % more to 26 % less), and it takes back what the split spends on a stop: from 1 % to 34 % more at the
  middle, and 433–601 ms where one thread needs none at the first element. At n = 2,000 the shape is the same (the
  receipt's §7). These are one box's rows on a pair without unit 5: what to expect, not the verdict.
- n = 2,000: a stop at the first element 126–146 ms split against 0; in the middle 382–485 against 309–316; never
  531–683 against 622–628; the control 537 against 624, the settle passes 593–732.
- **A stop does not stop the workers.** The engine walks its slices' futures lazily and cancels none
  (`vs.core/prog-h-fold-site`), so a split site that stops early answers while slices it no longer needs are still
  running. MEASURED in a run of the first version (8:08 to 8:12 PM ET, n = 8,000, each `-one` row placed right after
  the two split rows of its k; raw rows in `u5-step0-rows.txt`): one thread read 6,025–8,014 ms for 4,001 elements
  where 8,000 elements read 7,664–8,105 ms, on exactly half the allocation, and 3–14 ms for one element; run first,
  with nothing in flight, the first version read 1,893–1,939 ms for 2,001 elements of 4,000 and 1 ms for one. The
  time a split row answers in does not hold that cost, so the bench orders its rows as above.
- A `VS_PAR=0` run of a copy of the first version, taken first as the one-thread arm, read as the split does (row E
  above): that is why the `-one` rows exist.

**The coordinator's front defects (a) and (b)**, recorded with these commands (the ruling is quoted above, under
(c)); neither is root-caused or worked around here.

- **(a) THE INCREMENTAL RUN runs a `def` before an earlier top-level form.** `d.vs` is `(ns dbl) (println "A top-level
  println") (def y (do (println "B inside a def") 2)) (let [x 1] (println "C inside a let" x)) (defn f [] (println
  "D inside a called fn")) (f)`. `bin/vs run d.vs` printed B, A, C, D, twice in a row (8:29 PM ET);
  `VS_RUN_SESSION=0 bin/vs run d.vs`, the whole compile, printed A, B, C, D (8:35 PM ET). Clojure prints A first.
- **(b) One incremental run printed a top-level `let`'s output twice.** `c.vs` (no library; a top-level `(println
  "START")`, then a `let` that prints `SEEDS` and seven timed rows): `bin/vs run --max-threads 4 c.vs` printed the
  `let`'s eight lines at the end of the compile, without `START` and with other timings (the boxed stage over 4,000
  elements 46 ms on one thread, where the run after read 4,255), then `START` and the eight lines again. `d.vs`, whose
  forms hold no fold site, printed once. Which step printed the first block is not established here.

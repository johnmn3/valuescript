# Unit N, step N.0: the baselines (2026-12-11)

Type-system unit N (`docs/type-system/UN-one-number-system.md` §3 N.0). Measured on branch `ts/unit-n` at
`118cc688a505` (main's head), the tree's shipped pair (builder `53e611a8919c290b`), engine pack
`linux-x86_64` (`out/vs 7cc95c6d5f03af71`), one cloud box: Intel Xeon 2.30 GHz, 4 cores, 15 GB, wasmtime 45.0.1,
OpenJDK 21.0.13.1, Clojure CLI with Clojure 1.12.0. Every heavy job ran alone, in the background, with its log; the
logs are in this folder. Times are US Eastern.

Nothing here turns a test green. It fixes the numbers steps N.2 to N.7 are measured against.

## 1. The per-op rows against the JVM (N.0 a)

`test/perf/scoreboard/num_rows.clj` (`ns perfc.num-rows`, new on this branch) is the 17-row program of UN §2.7. The
command, 2:29 PM to 2:35 PM ET (5 min 58 s wall, of which about 3 min was the board tool's own first compile on this
box):

```
bin/vs bench --prog test/perf/scoreboard/num_rows.clj --ns perfc.num-rows --out <abs>/num-rows-board.tsv
```

VS at n = 100,000 and the JVM at n = 1,000,000, 3 fresh processes a side after one untimed run, the median with its
low and high (`num-rows-board.txt`, `num-rows-board.tsv`). Every answer agrees (17 of 17). `MODE` printed
`checked-pre-L1` on VS (no `vs.core/long-overflow-mode` yet) and `jvm` on the JVM.

| row | VS ns | JVM ns | VS ÷ JVM | what the row runs on today (read from the emitter, not from a compile dump) |
| --- | --- | --- | --- | --- |
| `add-unchecked` | 0.004 | 0.277 | ×0.015 | rung op 6, the bare `i64.add`; at 0.004 ns the C compiler has closed the loop, so this is not a per-op price |
| `mul-long` | 0.196 | 1.0 | ×0.195 | rung op 3 behind E1's window |
| `rem-mod` | 2.2 | 8.3 | ×0.271 | rung ops 62, 64 |
| `add-long` | 0.326 | 0.518 | ×0.629 | rung op 1, checked (the flag and its arm) |
| `eq-long` | 0.266 | 0.255 | ×1.0 | rung op 15 |
| `quot-long` | 8.1 | 2.6 | ×3.1 | rung op 63 (zero test, -1 test, `i64.div_s`) |
| `mul-unchecked` | 0.101 | 0.028 | ×3.6 | rung op 8; both sides are under one cycle an op |
| `add-boxed` | 331.5 | 9.0 | ×36.9 | an untyped operand (`nth v`): the `num-add` row over boxes |
| `eq-boxed` | 404.3 | 10.5 | ×38.5 | an untyped operand: the `num-equals` row |
| `div-ratio` | 1,769.6 | 16.6 | ×106.3 | `/` of longs: the `num-div` row, then `integer?` |
| `double->long` | 228.5 | 2.1 | ×109.5 | `(long (* i 0.75))`: the product boxed, then F3f's door |
| `dbl-boxed` | 650.1 | 4.5 | ×145.9 | an untyped Double operand: rows |
| `eqeq-mixed` | 311.1 | 1.1 | ×287.2 | `==`: no rung op, the `num-equiv` row |
| `dbl-math` | 1,309.8 | 4.3 | ×304.2 | `/` of doubles: no rung arm, the row |
| `long->double` | 588.4 | 0.550 | ×1,069.4 | `(double i)`: no rung arm, the row |
| `add-exact` | 525.1 | 0.317 | ×1,657.9 | `clojure.math/add-exact`: three shim frames, then the `num-addx` row |
| `bits-64` | 1,356.0 | 0.568 | ×2,389.1 | a three-operand `bit-xor`: the rung types bit ops at two operands only (`w5-rung-call-mt`, ops 22–28), so the call is a row over boxes |

Geomean VS ÷ JVM ×18.9. Five rows are at or under the JVM today; twelve are over, ten of them because the operation
has no arm on the rung and calls a kernel row over boxed operands. Those ten are UN §2.2's "change" cells: step N.2.

**Two row bodies differ from the spec's text**, each because the spec's body cannot be a row (both measured on the
JVM, `num-rows-jvm-n100000-first.txt` is the run before the second fix):

- `bits-64`: UN §2.7 shifts `acc` right by 3. That recurrence has period 32 and answers 0 at n = 100,000 and at
  n = 1,000,000, so an emitter that computed nothing would agree. The file shifts by 1: 589140992 at n = 100,000,
  8057899139924 at n = 1,000 on both sides.
- `dbl-math`: UN §2.7's `(+ (/ x 1.0000001) (* 0.5 (- x 0.25)))` grows by ×1.5 a trip and is `##Inf` from about trip
  1,750. The file subtracts the other way, `(- 0.25 x)`, which settles at 0.24999995000001496 on both sides.

**The file as committed.** After the board ran, the row file was put through the fleet formatter (`cljfmt fix`) and
given two reasoned kondo suppressions (its `ns` name, the `vs.core` call), which the pre-commit lint requires; no row
body changed. Run again on VS at n = 1,000 (3:08 PM ET, `num-rows-vs-n1000-as-committed.txt`, 1 min 7 s): all 17
answers equal the earlier n = 1,000 run's, and the JVM's at n = 1,000 (`num-rows-jvm-n1000-as-committed.txt`).

**An exploratory run at n = 1,000** on VS (`num-rows-vs-n1000.txt`, one process, 2:22 PM ET) gave the same picture
before the board ran; it is kept only because it is the first run of the file.

## 2. The two models side by side (N.0 a)

The phase-0 receipt's program (`docs/receipts/2026-12-11-type-system-phase0/numbers_bench.vs`, six rows, 10^7
iterations after a 1,000-iteration warm-up) run twice with `bin/vs run` on this box, 2:35 PM and 2:36 PM ET, one run
each (`two-models.txt`): as written (a user namespace), and a copy outside the tree whose `ns` form carries the
marker (not committed, so no new file carries it).

| row | one model (user namespace) | marked model | ratio | phase-0 receipt §6 (another box) |
| --- | --- | --- | --- | --- |
| add-long | 3 ms | 33 ms | ×11 | 4 · 54 |
| mul-long | 1 ms | 32 ms | ×32 | 1 · 58 |
| add-dbl | 6 ms | 33 ms | ×5.5 | 8 · 55 |
| div-int (`quot`) | 34 ms | 3,949 ms | ×116 | 51 · 6,154 |
| eq-num (`=`) | 2 ms | 2,482 ms | ×1,241 | 3 · 3,901 |
| bits | 2 ms | 34 ms | ×17 | 2 · 57 |

The answers agree except the one the phase-0 receipt named: the marked model prints add-dbl's `5000000.0` as
`5000000`. The compiler and the toolchain are written in the right-hand column.

## 3. The compile price (N.0 b)

The corpus's own arithmetic moves from the intrinsic path to the user path at N.6. What that puts at risk is the time
the compiler takes to compile a form, so these are the figures the move must not exceed. Both were taken on this box, on
the tree and builder above.

**An edit (`t-edit`).** `toolchain/fast-loop` over the landing's dev image `57f9a2af668a8459`, the native embedder
(`VS_EMBED=src/engine/aot/out/vs-embed-native`), 2:51 PM ET, 41.1 s for the whole receipt (`fast-loop.txt`):

```
FAST-LOOP: 30/30 right · T-edit max 665 ms · 30 under 1000 ms · 0 traps/X rows -> GREEN (2026-12-11 02:52:04 PM ET)
```

`toolchain/prices.tsv`'s `t-edit` row is 0.556 s (2026-10-31, another image). An edit's total is the session's compile
(the row's `compile` column) plus the loader's load plus the call; the compile column is the part the compiler's own
speed reaches:

| case (file) | compile, ms, each edit | total, ms, each edit |
| --- | --- | --- |
| `vs-prim-size` (analyzer.vs) | 43 44 42 44 45 43 | 354 352 349 366 354 62 |
| `lu-mentions?` (analyzer.vs, a numeric leg and a self-call) | 70 73 70 74 | 476 157 492 155 |
| `pathlast` (core.vs, a numeric leg) | 46 49 46 45 | 365 78 372 73 |
| `reader-octal` (reader.vs) | 45 44 | 346 65 |
| `resolve-in` (core.vs) | 56 112 | 274 364 |
| `str-vector` | 64 59 | 551 305 |
| `multi-arity` | 85 85 | 568 348 |
| `value-def` | 23 22 | 263 28 |
| `value-atom` | 62 62 | 583 342 |
| `defmacro` | 381 375 378 117 | 655 665 658 124 |

**The records check and a corpus form's harvest.** `bin/vs build --plan` on the clean tree: `VS-BUILD stale set: 0
records in 0 files`, 52.9 s wall, exit 0 (`build-plan.txt`).

The harvest of one edited corpus form (`harvest-form`, 22.3 s in `toolchain/prices.tsv`) is **RED on this box and so
not measured**. The command, with `src/vs/core.vs:10091` edited from `(>= (+ i 1) …)` to `(>= (+ 1 i) …)`
(`prog-h-coll-pathlast?`):

    bin/vs build

2:53:17–3:03:33 PM ET, 10 min 16 s wall, exit 1 (`build-harvest.txt`; the harvest's own lines without their 8,514
per-record rows are `build-harvest-summary.txt`):

    VS-BUILD stale set: 1 records in 1 files (02:54:09 PM ET)
      corpus src/vs/core.vs 1
    RECORDS-WRITE: units 2840 · records changed 2840 · diverged 0
    HARVEST: src/vs/core.vs · minter 53e611a8919c290b · stale 2840 doubled 0
    VS-BUILD RECORDS-CHECK: definitions 19432 · stale 2840 · doubled 0 …

Every one of the 2,840 stale lines has one reason: `minted by 53e611a8919c290b, unverified: no record of
src/vs/core.vs shows it reproducing the output of the tree's builder of record fcd4192b7ff4b5b6 (a copied or
fresh-root record)`. `53e611a8919c290b` is this tree's `valuescript.wasm`; the committed records name
`fcd4192b7ff4b5b6`. The one rewritten record compared with its committed text, `vs.core/-atom?`: same `fn.wasm`
digest, the `span` line gone, the `pos` rows carrying file line numbers (3528) where the committed ones are relative
to the form (1), the minter changed. Whether the other 2,839 differ the same way was not read.

Provenance: tree `118cc688a505` plus the one-line edit; `bin/vs` on the native front; the first `vs build` on this
box, with no `.work/vs-build` and no `~/.cache/vs-session` before it, so its wall also holds the harvest tool's
compile (`.work/vs-build/session-start.wasm`), the records bundle and the pair's precompile. It was run once. The
tree was restored afterwards (`git checkout -- src/vs/core.vs records/`, `git clean -fdq records/`).

What it means for this unit: a lane on this box cannot bank a corpus edit's records with `vs build`. A corpus edit is
written on the branch, checked in the dev image's session (the t-edit loop above, which is green), and its records
are written by the coordinator's landing.

## 4. The census tool (N.0 c)

`toolchain/num-census.vs` is written and was run over the 711 marked sources: 18,303 sites (`text` 14,139 · `bits`
1,558 · `class` 930 · `declare` 623 · `byte` 284 · `toint32` 202 · `div` 182 · `wide` 172 · `print` 139 · `eq` 28 ·
`hash` 27 · `ovf` 19 · `hint` 0). The run, its commands, the per-home tables and the tool's limits are their own
receipt: `docs/receipts/2026-12-11-unit-n-census/`.

## 5. The ClojureScript layer (N.0 d)

UN §2.1's third layer names five functions `cljs.core` has and `clojure.core` does not. ClojureScript 1.11.132 on
Node 22 (`clojure -M -m cljs.main -re node cljs-oracle.cljs`, 2:15 PM ET; `cljs-oracle.cljs`, `cljs-oracle.txt`):

| name | forms | ClojureScript answers |
| --- | --- | --- |
| `imul` | `(imul 65536 65536)` · `(imul 2147483647 2)` · `(imul -5 12)` · `(imul 1103515245 12345)` | 0 · -2 · -60 · -740563387 |
| `int-rotate-left` | `(int-rotate-left 1 31)` · `(int-rotate-left -2147483648 1)` · `(int-rotate-left 305419896 8)` | -2147483648 · 1 · 878082066 |
| `bit-shift-right-zero-fill` | `(… -1 1)` · `(… -1 28)` · `(… 16 2)` | 2147483647 · 15 · 4 |
| `js-mod` | `(js-mod -7 2)` · `(js-mod 7 -2)` · `(js-mod 7.5 2)` | -1 · 1 · 1.5 |
| `bit-count` | `(bit-count 0)` · `(bit-count 255)` · `(bit-count -1)` · `(bit-count 4294967295)` | 0 · 8 · 32 · 32 |

**What VS serves today.** In a user namespace, none of the five: each `bin/vs -e '(<name> …)'` answers `Unable to
resolve symbol: <name> in this context` (`cljs-names-vs.txt`, 2:20 PM ET). Under the CLJS dialect
(`--vs-dialect "cljs"`) the analyzer rewrites two of them (`src/vs/analyzer.vs:20910` `js-mod` to `rem`, `:20914`
`bit-shift-right-zero-fill` to `vs.cljs/ushr`); `imul` exists only as the `js/Math.imul` shim
(`src/js/Math.vs:34`) and as private helpers (`src/vs/base/atom.vs:137`, `src/clojure/lang/Murmur3.vs:18`);
`int-rotate-left` and `bit-count` have no definition under those names. The JDK spellings are the rung's:
`Long/bitCount` is op 36 (`jit_wasm.vs:3543`). `(unchecked-multiply-int 65536 65536)` answers 0 in a user namespace,
ClojureScript's `imul` answer. Two side probes, `(Long/bitCount 255)` and `(Integer/rotateLeft 1 31)` through
`vs -e`, were stopped at a 60 s bound while the shim compiled and say nothing.

All five ClojureScript answers are 32-bit: under the one model each is a composition of what §2.1 already answers
(`imul` is `unchecked-multiply-int`; `bit-shift-right-zero-fill` is the 32-bit spelling of UN §2.6's table; `bit-count`
of a 32-bit word is `Long/bitCount` of the word masked to 32 bits; `js-mod` is `rem`). Whether the one model takes
the five names into `clojure.core`'s vocabulary is not decided by this receipt.

## 6. Found while measuring

1. **The red tests' `mode` helper cannot run on today's pair.** `un_semantics_test.vs` and `un_alloc_test.vs` read the
   mode with `(try (vs.core/long-overflow-mode) (catch Exception _ :wrap))`, and UN §4 says the `try` "answers `:wrap`
   while the name is unresolved". Measured (`mode-helper-trip.txt`, which holds the program and its output, 2:05 PM ET): the call is
   `RUN-TRIP form 404 vs.core/long-overflow-mode` and the process exits 1; no `catch` sees it. So those two files
   cannot run at all before L1, and `num_rows.clj` reads the mode behind `(resolve 'vs.core/long-overflow-mode)`,
   which answers nil today without a trip (`vs-today-probe.txt`, the program and its output). Consequence for N.2: the name must be a
   var a program can `resolve`, not only a call the emitter folds.
2. **`(find-ns 'vs.core)` is false in a program on VS** (same probe), while `(find-ns 'clojure.core)` is true. The row
   file tells the JVM from VS by `(System/getProperty "java.vm.name")`, which is `"ValueScript"` on VS.
3. **Today's throws, as a program sees them** (`vs-today-probe.txt`): `(+ MAX 1)` "integer overflow" (D6's old
   message), `(clojure.math/add-exact MAX 1)` "long overflow", `(int 2147483648)` "integer overflow",
   `(long 1e19)` "Value out of range for long: 1.0E19".
4. **UN §2.4a cites the wrong table for the session's launch words.** `boot.vs:14351-14356` (`lazy`, `flushgate`,
   `handover`, `logstage`, `derive`) stages the tokens of the `VS_U1_OFF` environment mask (`u1_bit`,
   `boot.vs:14283-14288`), not the session verb's words. The session verb's own words (`units`, `exec`, `lazy`,
   `print`, `macros`, `library`, `census`) are compared inline at `boot.vs:16740-16764`. A session word reaches the
   corpus today as a kernel Var and a row: `exec` sets the Var `01 "ils"` (`boot.vs:16802-16808`) and the corpus asks
   `(__vs-session-exec?)` (`program_runtime.vs:29150`). The dialect, by contrast, reaches the analyzer as a form the
   front writes ahead of the program (`(--vs-dialect "cljs")`, `analyzer.vs:20838-20848`). N.2's `ovfthrow` word
   follows the first path.
5. **`toolchain/fast-loop` assumes the clone is named `vs`.** Its line 32 sets `VS="$REPO/vs"` with `REPO` two levels
   above the script, so in a clone named `valuescript` it sources `/…/vs/toolchain/git-layout`, which is not there.
   `toolchain/byform-link:17` has the same line. Run through a link named `vs` beside the checkout, `toolchain/fast-loop` is GREEN here (`fast-loop.txt`, §3).
6. **The first `vs bench` on a box compiles the board tool** (about 3 min here, `num-rows-board.txt`), and a new
   program's first `vs run` took 1 min 1 s to 2 min 11 s (compile, then the native build). Neither is inside a timed
   row; both are inside a session's wall clock.

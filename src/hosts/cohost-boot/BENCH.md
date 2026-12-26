# cohost on the VS kernel — the geomean bench

MEASURED 2026-12-04 ~8:00 AM ET, `scripts/cohost-boot bench` (log lines below are the run's own), on the native
launcher (`spike/chicory-selfhost/aot/out/vs-aot`; no wasmtime anywhere in the run). Tree: valuescript
`claude/beautiful-euler-4a2vht` at bee40163c, shipped pair 40da2138f0218288 (core f720211e51cec229), cohost vendored
under `vendor/cohost`. (The handoff named `~/workspace/httpkit-vs/BENCH.md`; that tree is not on this box.)

Each workload is one text, run three ways in the same booted module:

- **native** — the defn compiled into `vs_cohost_boot.vs`, called from the REPL (mean of 20 calls);
- **repl-vs** — the same defn evaluated by the module's REPL over VS's own core, `user` ns (mean of 3);
- **stock** — the same defn evaluated in `cohost.core` over the booted stock `clojure/core.clj` (mean of 3).

All three answers agreed on every workload (each run once before timing).

| workload | n | native ms | repl-vs ms | stock ms | stock / native | repl-vs / native |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| sum `(reduce + 0 (range n))` | 100000 | 0.183 | 154.7 | 2756.9 | 15049 | 845 |
| seq `(count (filter even? (map inc (range n))))` | 100000 | 4.43 | 837.2 | 2882.1 | 651 | 189 |
| map `(reduce (fn [m i] (assoc m i (* i i))) {} (range n))` | 10000 | 181.0 | 674.9 | 3007.7 | 16.6 | 3.7 |
| fib (recursive) | 20 | 0.917 | 404.0 | 2222.5 | 2425 | 441 |
| str `(apply str (map str (range n)))` | 10000 | 78.5 | 161.4 | 85.7 | 1.09 | 2.06 |
| freq `(frequencies (map #(mod (* % 7919) 1000) (range n)))` | 20000 | 857.7 | 1031.5 | 22983.0 | 26.8 | 1.20 |
| loop `(loop [i 0 acc 0] … (recur (inc i) (+ acc i)))` | 100000 | 0.065 | 1724.1 | 9905.0 | 151679 | 26402 |

**Geomean over the 7 workloads, same execution path (cohost.bench's shape — stock core vs the host's own core, both
through the host's eval): stock / repl-vs = 5.2** (sum 17.8, seq 3.44, map 4.46, fib 5.50, str 0.53, freq 22.3,
loop 5.74).

The other ratios mix execution modes: stock / native = 404, repl-vs / native = 77.7. On the VS host every `eval` is
the REPL's evaluator, which compiles a form to Clojure closures and walks them — "Nothing is compiled to wasm"
(`src/vs/repl/eval.vs:1-9`). The booted stock core is 721 forms through `eval`, so all of it runs interpreted, and so
does each workload's defn in both REPL columns; only the native column is compiled. The other cohost targets compile
their booted core with the host's compiler (JVM eval → bytecode, jank -O3, cljs/squint bundles: `cohost/aot.cljc`),
so their 2–10× is compiled stock vs compiled host core. VS has no runtime compile path in the embedded REPL today.

**Boot (separate):** `cohost.boot/boot!` over the whole core.clj 1.12.0 (721 forms) took **144.9 s**
(`BOOT-TIME: 144.898231254 s`); the whole bench run, boot and checks included, 724 s.

What the numbers say, measured only:

- The booted stock core runs inside the REPL's evaluator, so its ratio is interpretation plus stock core's own
  definitions; repl-vs isolates the evaluator over VS's compiled core.
- Tight numeric code (sum, loop, fib) is where native compile pays: 3–5 orders of magnitude.
- Collection-building workloads (map, freq) are slow natively too: 18 µs per `assoc` and 43 µs per element of
  `frequencies` in compiled code, against 0.65 ns per `loop` iteration. Their small ratios come from that slow native
  side, not a fast stock one. Not investigated here.
- `str` is near 1: the booted core takes `str` from the host (cohost `policy.cljc` `host-names`, line 31), so the
  per-element work is VS's compiled `str` in all three columns.
- Single run, means of 20 / 3 / 3 calls, no warm-up beyond the one agreement call; a fresh run will move each cell.

Run lines:

    BENCH: sum n 100000 values [4999950000 4999950000 4999950000] agree ms native 0.18319375 repl-vs 154.728312 stock 2756.9158276666667 ratio-stock 15049.180595225911
    BENCH: seq n 100000 values [50000 50000 50000] agree ms native 4.4268223 repl-vs 837.2306166666667 stock 2882.122505 ratio-stock 651.0590011711108
    BENCH: map n 10000 values [10000 10000 10000] agree ms native 181.038811 repl-vs 674.8568916666667 stock 3007.6503603333335 ratio-stock 16.61329050782008
    BENCH: fib n 20 values [6765 6765 6765] agree ms native 0.9165987 repl-vs 403.99197733333335 stock 2222.488954666667 ratio-stock 2424.713186552269
    BENCH: str n 10000 values [38890 38890 38890] agree ms native 78.4909334 repl-vs 161.444336 stock 85.69697 ratio-stock 1.0918072481477203
    BENCH: freq n 20000 values [1000 1000 1000] agree ms native 857.7309307 repl-vs 1031.5077263333333 stock 22982.99740533333 ratio-stock 26.79511322574872
    BENCH: loop n 100000 values [4999950000 4999950000 4999950000] agree ms native 0.0653024 repl-vs 1724.1169836666666 stock 9905.019033 ratio-stock 151679.24966004313
    BENCH: geomean stock/native 403.8282629973644 repl-vs/native 77.72711838532337 over 7 workloads

# usermanager-example: launch to the first page, JVM against VS

Measured 2026-12-25 (morning, ET) at 76bfdf3980b on one 4-core Linux x86-64 box, one side at a time. Same sources, same
libraries. JVM: `java -cp … clojure.main -m usermanager.main <port>`. VS: `vs run um_run.vs`, the program and its
libraries on cohost.core (the default core), `VS_TYPES=0`. A launch is timed from the process start to the first answered
`GET /`, polled every 20 ms.

| launch | JVM ms | VS ms |
|---|---|---|
| program never compiled on this machine | not measured from cold | 962711 |
| compiled, no boot snapshot yet | – | 11643 |
| compiled and snapshotted, one environment variable changed | – | 10678 to 31113 |
| compiled and snapshotted, nothing changed (alternating with the JVM) | 7394, 5432, 5221, 5696, 5426 | 938, 910, 951, 924 |

What the numbers say:

- **The VS launch that beats the JVM restores a snapshot of memory taken after the libraries loaded.** It does not load
  them. The JVM launches load the libraries from source every time. This row is launch time, not load time.
- **Loading the libraries is slower on VS than on the JVM.** The launch with no snapshot, which runs every top-level form
  of already compiled code, takes 11.6 s against the JVM's 5.2 to 7.4 s.
- **The first launch of a program is far slower**: 963 s, about 12 minutes of it the single-threaded compile and the rest
  the native build. The JVM has no such step.
- A changed environment variable discards the snapshot. 6ca2360c219 fixes that for a program that reads no variable
  while it loads (41 to 43 ms with one changed); usermanager's load reads one, so its row stands.

Goal 2 (`docs/cohost-in-vs/PLAN.md`) is therefore NOT met: the same-path load is about twice the JVM's, and a first launch
is over a hundred times it.

17 requests (lists, forms, saves, deletes, an unknown page, an asset) answered the same on both sides, but for two
differences: VS writes `Content-Type: text/html; charset=utf-8` where Jetty writes no space, and data saved on VS is lost
at a restart (its database is in memory).

### The compile session alone: the shipped builder against the round 1 builder (2026-12-25, evening, ET)

The recorded compile session of usermanager and its libraries (1,402 request lines, 3,691 compiled forms), replayed
without the front, the link, the native build and the start of the program. Same box, nothing else running (load 0.99
before the first run), the two builders in turn. The round 1 builder is a scratch pair over e079e6707ad and the
uncommitted compiler changes; it is NOT landed, and the three marked compiler files are still in the slow number mode.

| builder | run 1 | run 2 | run 3 | median | processor s, median |
|---|---|---|---|---|---|
| shipped | 349.9 s | 350.3 s | 347.7 s | 349.9 s | 343.5 |
| round 1 | 297.9 s | 302.2 s | 297.8 s | 297.9 s | 293.6 |

14.9 % less time for the same output: 23,653 modules, none really different. It is one stage of the first launch, not the
first launch, which has not been measured again and stands at 963 s against the JVM's 7.4 s. Goal 2 is still NOT met.

# Common operations: the default core against the VS core and the JVM

Measured 2026-12-25 at 6ca2360c219 on the same box: ns a call, one warmed run of each row (3 warm-up passes, then one timed),
the same source on all three (`vs run`, `VS_CORE=vs vs run`, `java clojure.main`), the program's native build already made.

| call | JVM | VS core | default core | default / JVM |
|---|---|---|---|---|
| `first` | 122 | 173 | 347 | 2.8 |
| `rest` | 1010 | 8612 | 9622 | 9.5 |
| `next` | 51 | 735 | 983 | 19.3 |
| `seq` | 66 | 8947 | 8979 | 136 |
| `conj` | 107 | 2462 | 2130 | 19.9 |
| `assoc` | 135 | 1992 | 4202 | 31.1 |
| `get` | 38 | 96 | 130 | 3.4 |
| `kw` | 57 | 93 | 120 | 2.1 |
| `nth` | 81 | 50 | 64 | 0.8 |
| `deref` | 56 | 128 | 859 | 15.3 |
| `swap` | 107 | 1052 | 2212 | 20.7 |
| `str2` | 749 | 385 | 398 | 0.5 |
| `count` | 52 | 172 | 202 | 3.9 |
| `+` | 116 | 141 | 361 | 3.1 |
| `=` | 172 | 3379 | 3414 | 19.8 |
| `vector?` | 67 | 311 | 502 | 7.5 |
| `instance?` | 34 | 5777 | 7191 | 212 |
| `protocol` | 58 | 96 | 134 | 2.3 |
| `record` | 51 | 77 | 106 | 2.1 |
| `apply` | 415 | 4119 | 67552 | 163 |
| `destr` | 118 | 387 | 1122 | 9.5 |
| `let-fn` | 49 | 2 | 3 | 0.1 |
| `str/split` | 797 | 11513 | 10042 | 12.6 |
| `re-find` | 246 | 10048 | 340154 | 1383 |
| `mapv1000` | 76699 | 294233 | 2136925 | 27.9 |
| `map1000` | 89378 | 2114166 | 3479241 | 38.9 |
| `filter1000` | 68573 | 1445807 | 2241431 | 32.7 |
| `reduce1000` | 45289 | 8332 | 17340 | 0.4 |
| `into1000` | 334284 | 11815179 | 12672775 | 37.9 |
| `for1000` | 63804 | 3864986 | 5250675 | 82.3 |
| `lazy1000` | 129764 | 15592111 | 16161697 | 125 |
| `sort1000` | 93030 | 2364 | 13106951 | 141 |
| `group1000` | 163906 | 12084188 | 11253061 | 68.7 |

`seq` of a four-item vector costs 9 µs on both cores, and what walks a sequence (`map`, `for`, `iterate`, `into`,
`group-by`) follows it. `apply`, `re-find` and `sort` are slow on the default core alone.

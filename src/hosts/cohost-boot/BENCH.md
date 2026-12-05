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

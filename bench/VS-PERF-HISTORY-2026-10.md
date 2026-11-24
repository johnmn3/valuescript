# Perf, October re-baseline: VSv1 (the April JS runtime) vs VSv2 (wasm) on BASE `19371a631`

**Question:** a week after the October survey (`VS-PERF-HISTORY.md`, 2026-10-03), with the UP1 finish work landed,
what runs on the wasm artifact now, how does it compare with the April JavaScript runtime on the same box, and where
VSv2 is slower — why: compile time, startup, run time, or memory?

**Answer (measured on one box, 2026-10-07/08, US Eastern):**

1. **Still only startup and nqueen run on the wasm artifact.** BASE's committed builder is stale, so the artifact
   measured is BASE's own bake (`570ba338`, made and verified FRESH here). It runs `hello` and nqueen N ≤ 14; none of
   the 8 blocked benchmarks completes. Their blockers moved: variadic `/`, the chunked-seq API and `transduce`/4 fell;
   matmul now runs 15 s and exhausts the 2 GiB slab; four programs are now refused at compile time (`auto>>`,
   `file-mmap`, `file-bytes`); JS host methods (`.sort`, `.join`, `.padEnd`, …) now fail as JVM-style _No matching
   method_.
2. **Where VSv2 is slower than VSv1: run time and memory — nqueen from N = 12.** Total wall **3.0× / 13.4× / 34.7×**
   slower at N = 12 / 13 / 14 (the survey: 1.9× / 8.2× / 18.9× on its box); peak RSS 1.27 GB at N = 14 against VSv1's
   flat 140 MB; N = 15 still ends at the 2 GiB slab. **Where VSv2 wins: startup** — 33 ms against 611 ms — so it is
   faster in total up to N = 11, and smaller in memory there (27 vs 140 MB). **Compile** is a separate 1.7–3.8 s step
   per program; VSv1 compiles in 17–50 ms inside its run.
3. **Why (measured):** the run-time gap is **roughly 40–60× per unit of work and does not grow with N** — the widening
   total ratio is VSv1's ~0.7 s startup washing out, so the survey's "the growing heap makes each step slower" does not
   hold. The memory grows because **every box made for an integer past 4,095 (one the 64K-entry box cache does not
   already hold) costs ~32 bytes that are never reclaimed during the run** (probes: RSS linear in iterations, 32.3 B
   each). And since 10-06 **every arithmetic and bit operation in user code returns a fresh box through the numeric
   tower** (`b1973a4`, UP1 A2 slice 3): compiled by BASE's committed builder, from before it, the same nqueen runs N =
   14 in 56.4 s at 376 MB on this box, against 82.8 s at 1,270 MB on BASE's bake; a bare counting loop goes from 50 ms
   / 23 MB (no allocation at all) to 700 ms / 146 MB.
4. **Since October, same box:** nqueen N = 14 is 1.38× slower and +7.0–7.3 % peak memory against October's artifact
   (60.0 s, 1,187 MB) — a 3× memory gain that landed between 10-03 and 10-05, given back by the routing.
5. **The two April pre-wasm regressions are still there on VSv1:** bedcov 2.16× (04-15 → 04-27), xduce_st 4.58×
   (program `ms=`, 04-14 → 04-27), sudoku 1.16× — the survey's ratios, reproduced. VSv2 cannot run bedcov or xduce_st
   yet.
6. **The re-baseline:** run-perf gate + heavy × 2 on BASE's bake. This box runs those same bytes 1.5× slower than the
   10-07 box, so HIGH_WATER.json was re-based (not ratcheted) under the standing rulings; perf-check passes.

## Setup

|                                                  |                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      |
| ------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Box                                              | Intel(R) Xeon(R) Processor @ 2.80 GHz, 4 cores (1 thread each), 15 GiB, L3 33 MiB, Linux 6.18; CPU steal 0 during runs (`vmstat`). A different box from the survey's (Xeon @ 2.10 GHz) and from the 10-07 collation's: see "This box" below                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          |
| BASE                                             | `19371a631` = origin/main at 11:21 PM ET 10-07, pinned for every measurement (origin did not move during the pass)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   |
| **VSv2**                                         | **BASE's own bake**: builder `570ba338` (3,995,139 B), core `ee8e31ed` (1,473,540 B) — made here from BASE with no source change (kernel-rebuild + `vs/toolchain/chain cut gen1 gen2 gen3 land`, 11:29–11:52 PM ET), fixed point gen3 = gen2, `check-artifact-freshness` FRESH, byte-identical to the UP1 final collation's bake of record. BASE's _committed_ builder `f87257fc` reads STALE (compiled at `c1b40f2e3`, 9 of 13 corpus files drifted) and does not carry the UP1 finish work, so it is not the artifact measured. Receipts: `perf-history/2026-10/receipts/step0-artifact.txt`. Run as `wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir <data>::/ <stem>.wasm [args]`, wasmtime 45.0.1 |
| **VSv1**                                         | the April trunk `1b37d45e` (2026-04-27, the survey's reference), scratch worktree, `npm ci --omit=dev --ignore-scripts`, run as `node bin/valuescript.js <file>.vs [args]` on Node v24.21.0 (the survey's invocation)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                |
| Older April runtimes (for the April regressions) | `f5c4e4282` (04-15) and `9579d90bd` (04-14), `valscript/`, `npm ci --ignore-scripts`, `node bin/valjean.js <file>.vlj [args]` — the survey's invocations                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             |
| Same program?                                    | Every runtime runs the same bytes for nqueen, matmul, bedcov, router_bench, auto_bench (04-27), the 1brc programs (blob hashes compared). **sudoku differs:** BASE's `sudoku.vs` was changed on 10-05 (`865e944dc`, UP1 A1 slice 2: it compares a char code where the April file compared a one-character string). Both are measured: BASE's file on VSv1 and VSv2, the April file on VSv1 and the 04-15 runtime                                                                                                                                                                                                                                                                                                                                     |
| Inputs                                           | 1brc files from `vs/bench/1brc/generate.js` via `perf/prepare-data`, frozen by sha256: `xd_50k.txt` `d97c628a…`, `1brc_1m.txt` `3beb8605…`, `1brc_test.txt` `17a76ce7…`; the same bytes preopened as the wasm guest's `/tmp` and placed at the real `/tmp` for Node                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  |
| Methodology                                      | run-perf's, applied to every runtime (`perf-history/2026-10/compare.py`): one job at a time on an idle box; per benchmark one discarded warm-up per runtime, then `reps` timed runs per runtime **alternating** (ABBA: odd reps VSv2 → VSv1 → older runtimes, even reps reversed); each run measured by `perf/measure1.py` (`os.wait4` of that process alone: wall, user, sys, peak RSS); medians (lower median); every run's output checked (a fast wrong answer is a failure); VSv2 compile = median of 3 `vs compile`; the 1-minute load recorded before every run. Reps: run-perf's for its rows (hello 10, nqueen 5, N = 14 3), 3 for the rest (the survey's), xduce_st 5                                                                       |
| Raw data                                         | `perf-history/2026-10/`: `run-perf/{gate1,heavy1,heavy2}/` (the UP1 runs that were banked), `compare/` (the VSv1-vs-VSv2 runs), `diag/` (the attribution runs), `receipts/`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          |

## Does it run today? (Unit 1)

`perf/inventory` on BASE's bake (11:54 PM – 12:00 AM ET) plus a real-receiver check of every interop call on a
benchmark's path (the nil probes cannot tell a served method from a missing one). Full tables:
`test/up1-conformance/perf/INVENTORY.md`.

| benchmark               | VSv2 on BASE's bake                                                                                                                                                                         | October (survey, artifact `2188b86b`)                     |
| ----------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------- |
| startup (`hello`)       | runs                                                                                                                                                                                        | runs                                                      |
| nqueen N ≤ 14           | runs, correct counts                                                                                                                                                                        | runs                                                      |
| nqueen N = 15 (default) | **rc 134** after 123.7–131.8 s at 1,970 MB: `out of bounds memory access` in `program/scat` — the 2 GiB slab ceiling                                                                        | rc 134 after ~62 s at 1,970 MB: `unreachable` in `rt-num` |
| matmul                  | **runs 15–17 s, then rc 134** at the slab ceiling (2,017–2,065 MB) in `user/matgen` < `program/rest:new` — before any multiplication                                                        | `RUN-TRIP /` (variadic `/`), 0.03 s                       |
| sudoku                  | `RUN-TRIP js/Math.floor`; then `.join` (_No matching method_)                                                                                                                               | `RUN-TRIP js/Math.floor`                                  |
| bedcov                  | `RUN-TRIP js/Math.imul`; then `.sort` (_No matching method_)                                                                                                                                | `RUN-TRIP js/Math.imul`                                   |
| auto_bench              | compile refuses `auto>>` (injest's macro, not in VS); then `js/Date.now`                                                                                                                    | `RUN-TRIP js/Date.now`                                    |
| router_bench            | `RUN-TRIP vs.http.router/router` (the parent stdlib is never compiled in); then `js/Date.now`, `js/Math.round`, `.padEnd`, `.toLocaleString`                                                | the same first blocker                                    |
| xduce_st                | compile refuses `file-mmap`; then `js/Int32Array.`, `js/Date.now`, and transduce's completion call `(f result)` meets the program's 2-arity `accumulate` (`ArityException`, as JVM Clojure) | `RUN-TRIP user/file-mmap`                                 |
| bench_xduce             | compile refuses `file-bytes`; then `js/Array.`, `js/Math.ceil`, `js/Math.round`, `.toFixed`, `js/Int32Array.`                                                                               | `RUN-TRIP user/file-bytes`                                |
| test_parallel_simple    | compile refuses `file-bytes`                                                                                                                                                                | `RUN-TRIP user/file-bytes`                                |

**What fell since October:** variadic `/` (`(/ 1.0 4 2)` → 0.125), the chunked-seq API (`chunk-buffer`,
`chunk-append`, `chunk`, `chunk-cons`), `transduce`/4, and on sudoku's path `.charCodeAt`, `.push`, `.pop`. **What
changed form but did not fall:** `.sort`, `.join`, `.padEnd`, `.toLocaleString`, `.toFixed` — a host-leg trip in
October, a JVM-style `IllegalArgumentException` (_No matching method … for class …_) now. **Still missing:**
`js/Math.floor/ceil/round/imul`, `js/Date.now`, `js/Array.` / `js/Int32Array.` (constructors), `file-bytes`,
`file-mmap`, `vs.http.router` (the parent stdlib), `auto>>`. No blocked benchmark runs to completion, so no status in
`benches.tsv` changed; matmul's new first blocker is a memory ceiling, not a missing name (`perf/KNOWN-ISSUES.md` #6).

## Same-box results (Unit 3; median wall, peak RSS)

`perf-history/2026-10/compare/summary.tsv`, 12:35–1:17 AM ET 2026-10-08, load 0.14 → 1.09 (VSv1's own GC threads lift
it to ~2 on auto_bench and router_bench). "Survey" = the October survey's pass 2 on its own box (they report) — a
different, faster box: see "This box" below; compare ratios, not seconds, across the two.

| benchmark · params               |                  **VSv2** (BASE's bake) |                                                                                    **VSv1** (04-27 `1b37d45e`) | VSv2 / VSv1 |               older April runtime, this box | survey (they report): VSv1 · Oct wasm |
| -------------------------------- | --------------------------------------: | -------------------------------------------------------------------------------------------------------------: | ----------: | ------------------------------------------: | ------------------------------------- |
| startup (`hello`)                |                      **33 ms**, 26.3 MB |                                                                                               611 ms, 136.2 MB |   **0.05×** |                                             | 0.476 s · 0.025 s                     |
| nqueen N=1 (fixed cost)          |                          53 ms, 27.5 MB |                                                                                               786 ms, 139.9 MB |       0.07× |                                             |                                       |
| nqueen N=9                       |                          66 ms, 27.8 MB |                                                                                               815 ms, 140.3 MB |       0.08× |                                             | 0.488 s · 0.034 s (pass 1)            |
| nqueen N=10                      |                         126 ms, 28.2 MB |                                                                                               756 ms, 139.8 MB |       0.17× |                                             | 0.490 s · 0.064 s (pass 1)            |
| nqueen N=11                      |                         482 ms, 30.9 MB |                                                                                               771 ms, 139.1 MB |       0.63× |                                             | 0.508 s · 0.230 s (pass 1)            |
| nqueen N=12                      |                        2.346 s, 50.8 MB |                                                                                               790 ms, 140.1 MB |   **2.97×** |                                             | 0.546 s · 1.064 s (1.9×)              |
| nqueen N=13                      |                      13.335 s, 200.7 MB |                                                                                               997 ms, 139.8 MB |   **13.4×** |                                             | 0.740 s · 6.073 s (8.2×)              |
| nqueen N=14                      |                    80.120 s, 1,272.9 MB |                                                                                              2.307 s, 139.6 MB |   **34.7×** |                                             | 1.942 s · 36.647 s (18.9×)            |
| nqueen N=15 (default)            |         **rc 134** at 131.4 s, 1,970 MB |                                                                                             10.699 s, 139.7 MB |           — |                                             | 8.861 s · trap at 61.9 s              |
| matmul N=1500                    |          **rc 134** at 16.9 s, 2,017 MB |                                                                                              7.822 s, 184.2 MB |           — |                                             | 4.077 s · trips (`/`)                 |
| sudoku N=200, BASE's file        |                   trips `js/Math.floor` |                                                                                             21.197 s, 193.9 MB |           — |                                             |                                       |
| sudoku N=200, the April file     | (not run: BASE's file is the benchmark) |                                                                                             21.042 s, 192.4 MB |           — |                   04-15: 18.110 s, 166.3 MB | 13.650 s · trips                      |
| bedcov N=1,000,000               |                    trips `js/Math.imul` |                                                                                             66.378 s, 510.1 MB |           — |                   04-15: 30.688 s, 488.9 MB | 35.769 s · trips                      |
| auto_bench                       |           refused at compile (`auto>>`) |                                                                                             80.779 s, 2,182 MB |           — |                                             | 35.488 s · trips                      |
| router_bench (18 × (2 s + 5 s))  |           trips `vs.http.router/router` |                                                                                            128.039 s, 3,197 MB |           — |                                             | 127.340 s · trips                     |
| xduce_st 50k rows, program `ms=` |        refused at compile (`file-mmap`) |                                                                         `ms=` 18,875 (wall 19.842 s, 1,887 MB) |           — | 04-14: `ms=` 4,118 (wall 5.521 s, 617.5 MB) | `ms=` 12,628 · trips                  |
| bench_xduce 1M rows              |       refused at compile (`file-bytes`) | **did not finish**: 7,797 MB at 106.8 s, still growing ~60 MB/s, stopped by hand before the 15 GiB box ran out |           — |                                             | fails (`[object Promise]`) · trips    |
| test_parallel_simple 10k rows    |       refused at compile (`file-bytes`) |                                                                                      wrong output: `lines: {}` |           — |                                             | `lines: {}` · trips                   |

Reps: hello 10, nqueen 5 (N=14, 15: 3), xduce_st 5, the rest 3; every timed run's output checked (all VSv1 rows that
completed printed the expected answer; bedcov `8195494005`, matmul `-143.5001666666568`, sudoku's first board, xduce_st
`keys=407` — the frozen input has the survey's 407 stations). VSv2 compile (median of 3 `vs compile`): 1.70 s
(hello), 1.72–1.79 s (nqueen), 1.76 s (matmul), 3.63–3.76 s (sudoku, bedcov, router_bench). The UP1 runs that were
banked (run-perf, Unit 2) agree with these within 3–6 %: hello 34 / 34 / 36 ms, N=12 2,473 / 2,414 / 2,423 ms, N=13
13,649 / 13,376 / 13,339 ms, N=14 81,843 / 80,159 ms.

**Only hello and nqueen N ≤ 14 run on both runtimes** — everything below that attributes a gap is about them; the
other seven are VSv1-only today.

## Where VSv2 is slower than VSv1, and why (Unit 4)

### The four costs, on the programs that run on both

| cost         | VSv2 (BASE's bake)                                                                                                                                                                                                                                                                                                                                                                                   | VSv1 (04-27)                                                                                                                                                                   | which is slower                                                                                                         | how measured                                                                         |
| ------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ----------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------ |
| **compile**  | 1.70 s for `hello`, 1.72–1.79 s for nqueen, 3.6–3.8 s for the larger programs — a separate step (`vs compile`: the 4 MB builder under wasmtime reads, analyzes, emits, links over the 1.47 MB core). 1.04 s of hello's 1.70 s is the builder's own fixed start (`vs-wasm-leg --cli count hello.vs`: start the builder, read one form; median of 5, 162 MB); the rest is analysis, emit and the link. | 17–50 ms of CPU inside each run (the reader / analyzer / macros / IR / JIT-emit modules' self time)                                                                            | **VSv2, ~35–100×** — but outside the run: it is paid once per program, not per execution                                | `compare.py` (median of 3 `vs compile`); `node --cpu-prof`, `diag/cpuprof/*.top.txt` |
| **startup**  | 33 ms (`hello`: wasmtime start, instantiate, boot-init, one `println`); 53 ms for nqueen.wasm at N = 1                                                                                                                                                                                                                                                                                               | 611 ms (`hello`), 786 ms (nqueen N = 1): the VS runtime's boot (`eve/sio.js` .vscache page reads, `hamt`, `sha256`, `xxh3` — ~270 ms) and Node's module loading (~260 ms)      | **VSv1, 15–18×**                                                                                                        | medians of 10 / 5 runs; the VSv1 split from one CPU profile                          |
| **run time** | nqueen `wall(N) − wall(1)`: 2.29 s / 13.28 s / 80.07 s at N = 12 / 13 / 14                                                                                                                                                                                                                                                                                                                           | 4 ms / 211 ms / 1,521 ms by the same subtraction (N ≤ 12 is inside VSv1's ±30 ms startup noise); its JIT-emitted code's CPU self time in one profiled run: 94 / 345 / 1,704 ms | **VSv2, roughly 40–60× on run time alone at N = 13–14** (38–63× by the two methods: N = 13 63× / 38×, N = 14 53× / 47×) | medians; `diag/cpuprof/nqueen.n1{2,3,4}.top.txt`                                     |
| **memory**   | peak RSS above the N = 1 baseline (27.5 MB): 23 / 173 / 1,245 MB at N = 12 / 13 / 14; the 2 GiB slab ceiling (1,970 MB) at N = 15                                                                                                                                                                                                                                                                    | flat: 139–140 MB at every N (its boot heap; V8's GC keeps the run's garbage out of RSS)                                                                                        | **VSv2** at N ≥ 13; below that VSv2 is ~110 MB _smaller_                                                                | `os.wait4` peak RSS of each run                                                      |

So the total-wall picture — VSv2 faster up to N = 11, then 3× / 13× / 35× slower — is two costs pulling opposite ways:
VSv2's ~0.7 s startup advantage, and a **run-time gap of roughly 40–60× that does not grow with N**. Per unit of work
the gap is flat: VSv2's run time grows ×5.79 (N 12→13) and ×6.03 (13→14), VSv1's ×7.21 (13→14) and ×6.52 (14→15) — the
work itself grows ~6–7× per N (more than the solution count's ×5.2 / ×5.0). The widening ratio in the survey's table
(1.9× → 8.2× → 18.9×) and in this one (3.0× → 13.4× → 34.7×) is VSv1's fixed startup washing out of the denominator,
not VSv2 slowing down per step. **This answers the survey's open inference ("the growing heap makes each step slower")
in the negative:** VSv2 per-solution run time goes 161 → 180 → 219 µs at N = 12 / 13 / 14, while VSv1's own
per-solution work rises 2.9 → 4.2 → 4.4 µs over N = 13 / 14 / 15 — the same rising shape; the heap's growth costs page
faults (VSv2 sys time 48 ms at N = 12, 1,154 ms at N = 14: 1.4 % of that run), not a per-step slowdown.

### nqueen's memory growth: loop allocation with no reclamation? — yes, measured

1. **RSS is proportional to the work done.** VSv2's peak RSS above baseline grows ×7.43 (N 12→13) and ×7.19 (13→14) —
   the work's own growth rate (above) — and hits the 2 GiB slab ceiling at N = 15. Nothing is returned during a run.
2. **A box made for an integer past 4,095 costs ~32 bytes that are never reclaimed, and ~110 ns.** The probes
   (`perf-history/2026-10/probes/`, `diag/diag.jsonl`) run the same number of loop iterations with the counter above or
   below the runtime's 4,096-entry small-int box table (`cbox_i32` in `kernel/wasm/program_runtime.vs`: a value
   < 4,096 comes from a static table, a larger one from a 64K-entry hash cache, else a fresh slab box):

   | probe (VSv2, BASE's bake)           |                     1M iterations |              2M |               4M | slope                                                                |
   | ----------------------------------- | --------------------------------: | --------------: | ---------------: | -------------------------------------------------------------------- |
   | `box_big` (counter runs past 4,095) |                   218 ms, 53.9 MB | 422 ms, 84.8 MB | 700 ms, 146.3 MB | **161 ns** (131 user + 32 sys) and **32.3 B retained** per iteration |
   | `box_small` (counter stays < 4,096) |                    94 ms, 23.4 MB | 168 ms, 23.4 MB |  239 ms, 23.6 MB | 48 ns, 0.1 B per iteration                                           |
   | VSv1, both probes                   | 690–744 ms, 136–138 MB at every n |                 |                  | its startup; the loop itself is not measurable above it              |

3. **Why a number is boxed at all: since 2026-10-06, every arithmetic and bit operation in user code is a call into the
   numeric tower.** `b1973a4` (UP1 A2 slice 3, "arithmetic over the numeric tower", 10-06 05:15 UTC) routes
   `inc` `dec` `zero?` `<` `>=` `bit-and` `bit-or` `bit-xor` `bit-shift-left` `unsigned-bit-shift-right` … in a user
   namespace to `vs.core/num-*` (`vs/src/vs/analyzer.vs` `num-arith-name` / `num-cmpbit-name`); each is
   `n_arith` → `mk_lng` → `cbox_i32` (`program_runtime.vs`): a boxed Long returned per operation, intermediates
   included. The code each builder emits for nqueen's `user/nq-solve` (`diag/codegen/nq-solve-calls.txt`, wasm2wat of
   the same source):

   | builder                                                                                                                     | `nq-solve` | calls                                                                                                                                                                                                            |
   | --------------------------------------------------------------------------------------------------------------------------- | ---------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
   | `f87257fc` — BASE's committed builder (compiled at `c1b40f2e3`, 10-06 12:34 AM ET; `b1973a4` is not its ancestor — checked) | 844 lines  | 19 `box-i32`, 13 `box-f64`, 17 `aget`/`aset`, 4 `make-array`, 2 `number-zero?` — the arithmetic inline                                                                                                           |
   | `570ba338` — BASE's bake                                                                                                    | 472 lines  | **30 numeric-tower calls** (`num-inc` 6, `num-bor` 5, `num-shl` 4, `num-dec` 4, `num-lt` 3, `num-band` 2, `num-ushr` 2, `num-zero?` 2, `num-bxor` 1, `num-ge` 1), 14 `box-i32`, 17 `aget`/`aset`, 4 `make-array` |

4. **The same-box isolation.** The same probe and the same program, compiled by the two builders, run here:

   |                                                         |           `f87257fc` (before the routing) | `570ba338` (BASE's bake) |
   | ------------------------------------------------------- | ----------------------------------------: | -----------------------: |
   | `box_big`, 4M iterations                                | **50 ms, 23.5 MB** — no allocation at all |         700 ms, 146.3 MB |
   | `box_small`, 4M iterations                              |                            40 ms, 23.5 MB |          239 ms, 23.6 MB |
   | `arr_small`, 4M iterations (+ one `aget` / `aset` each) |                           417 ms, 23.8 MB |          715 ms, 24.9 MB |
   | nqueen N = 12 (median of 3)                             |                          1.685 s, 29.0 MB |         2.339 s, 47.7 MB |
   | nqueen N = 13                                           |                          9.725 s, 69.3 MB |       13.769 s, 197.7 MB |
   | nqueen N = 14                                           |                        56.379 s, 376.3 MB |     82.782 s, 1,270.2 MB |

   At N = 14 the routing costs **1.47× run time and 3.4× peak memory**. It is not the whole gap to VSv1: before it,
   `f87257fc` was already ~37× slower than VSv1 on nqueen's run time at N = 14 (56.4 s against VSv1's ~1.5 s) and its
   memory still grew with the work (29 → 69 → 376 MB) — every value nqueen stores into an array past 4,095 is a box,
   and its 17 array accesses per loop body are calls into `prog--aget--2` / `prog--aset--3`. Measured
   (`probes/arr_small.vs`, the counter kept below 4,096): one `aget` + `aset` pair of a small value costs **123 ns** on
   BASE's bake and **90 ns** on `f87257fc`, with no allocation (`arr_small` − `box_small` per iteration, 1M → 4M); at
   up to 17 such calls per loop body, array access alone is on the order of a microsecond per step, against V8's
   inlined array access in VSv1.

### What changed since October — the landing walk

nqueen compiled by every committed builder landing since 10-05 and by 10-03's (`be999b84`, through its own launcher —
BASE's launcher asks for a source map that builder cannot attach), on this box (`diag/diag.jsonl`; N = 12 median of 3,
N = 13 and 14 one run each after a warm-up; peak RSS repeats within ~6 % at N = 12 and ~1 % at N ≥ 13 across this
session's runs):

| builder                                                                                          | landed        |                      N = 12 |                      N = 13 |               N = 14 |
| ------------------------------------------------------------------------------------------------ | ------------- | --------------------------: | --------------------------: | -------------------: |
| `fcfdc156` (`be999b84`, the UP1 perf work's 10-03 artifact — HIGH_WATER's first `up1.*` figures) | 10-03         |            1.816 s, 46.2 MB |           9.817 s, 198.2 MB | 60.019 s, 1,186.6 MB |
| `16a239cd` (`e250cea`)                                                                           | 10-05         |            1.620 s, 28.7 MB |            9.371 s, 68.6 MB |                      |
| `facc8fe9` `92f093bc` `38becb45` `9df94000` `c4bd5282` `0efe547a` (6 landings)                   | 10-05 / 06    | 1.588–1.708 s, 28.7–29.0 MB | 9.097–9.626 s, 68.8–69.3 MB |                      |
| `f87257fc` (`ae40f68`, BASE's committed)                                                         | 10-06         |            1.685 s, 29.0 MB |            9.725 s, 69.3 MB |   56.379 s, 376.3 MB |
| **`570ba338` (BASE's bake)**                                                                     | not committed |            2.339 s, 47.7 MB |          13.769 s, 197.7 MB | 82.782 s, 1,270.2 MB |

- Between 10-03 and 10-05 nqueen's memory fell ~3× (N = 13: 198 → 69 MB) at about the same speed; which landing did it
  is not measured here (the shallow history starts 10-01; `be999b84` → `e250cea` was not walked).
- Every committed landing from 10-05 to BASE's committed artifact is flat (±4 % wall, ±1 % RSS).
- BASE's bake gives the 10-05 memory gain back and more: N = 14 at 1,270–1,273 MB is **+7.0–7.3 % over October's
  1,186.6 MB** (the HIGH_WATER.json red of Unit 2, now confirmed on one box), and it is 1.38× slower than October's
  artifact at N = 14 (82.8 s vs 60.0 s). The bake differs from `f87257fc` by the UP1 collations (reclamation, A5, A2,
  the WAT work, bodies, state, eval-libs, literals); the nq-solve diff above is the A2 routing alone.

### matmul and nqueen N = 15: the slab ceiling

Both end at the same place: the run's retained allocation reaches the 2 GiB slab (32,767 pages; linear memory
`0x7ff10000`) and the next access faults — nqueen at N = 15 after 123.7–131.8 s (`program/scat`), matmul after
15–17 s inside `user/matgen` < `DIRECT/shape-3` < `program/rest:new` (the 3-argument `*` of `(* tmp (- i j) (+ i j))`
building a rest list), before its multiply starts. VSv1 runs both in 139.7 MB / 184.2 MB. Growth at nqueen's rate
(×~7 per N from 1,270 MB) puts N = 15 at several GiB, so N = 15 cannot complete on this artifact by any box.

## The two April pre-wasm regressions — still there?

**On VSv1, yes — both, at the survey's size, on this box** (the April runtimes re-run alternating with the 04-27 trunk,
same source bytes, same frozen inputs):

| benchmark                        |                             earlier April runtime |          04-27 `1b37d45e` (VSv1) |                     change, this box | change, survey (they report) |
| -------------------------------- | ------------------------------------------------: | -------------------------------: | -----------------------------------: | ---------------------------: |
| bedcov N = 1,000,000             |             04-15 `f5c4e4282`: 30.688 s, 488.9 MB |               66.378 s, 510.1 MB |                     **2.16× slower** |                        2.05× |
| xduce_st 50k rows, program `ms=` | 04-14 `9579d90bd`: 4,118 (wall 5.521 s, 617.5 MB) | 18,875 (wall 19.842 s, 1,887 MB) | **4.58× slower** (`ms=`; 3.59× wall) |                         5.0× |
| sudoku N = 200 (the April file)  |                         04-15: 18.110 s, 166.3 MB |               21.042 s, 192.4 MB |                         1.16× slower |                        1.17× |

VSv1 is fixed code, so this re-measure says the box reproduces the survey's ratios; the regressions are properties of
the 04-27 trunk. xduce_st's regression comes with 3.1× the peak memory (617.5 → 1,887 MB).

**On VSv2, neither can be measured yet:** bedcov stops at `js/Math.imul` (then `.sort`), xduce_st is refused at
compile (`file-mmap`, then `js/Int32Array.`, `js/Date.now`, and transduce's completion arity). Their bounds stay armed
in HIGH_WATER.json (`plb2.bedcov.vs.tracked_regression` ≤ 35,769 ms, `1brc.xduce_st.vs.50k.tracked_regression` `ms=` ≤
12,628) — figures from the survey's faster box: on this box the 04-27 runtime itself reads 66.4 s and `ms=` 18,875,
over both bounds. The first VSv2 run of either must be judged against an April runtime re-run on the same box, not
against those seconds.

## This box, and the re-baseline (Unit 2)

- **This box is slower than both earlier boxes, and by workload.** The same April code runs 1.19–1.45× slower here than
  on the survey's box on nqueen and startup, 1.54× on sudoku, 1.86–1.92× on bedcov and matmul, 2.28× on auto_bench (the
  04-15 runtime: 1.55–1.76×); BASE's bake — the same bytes the 10-07 collation banked — runs nqueen 1.5–1.6× slower here
  than on the 10-07 box, at identical peak RSS (50.7 → 50.8 MB, 200.9 → 200.8 MB). Only same-box ratios compare.
- **The banked numbers.** `run-perf --tier gate` (12:08 AM ET) and `--tier heavy` twice (12:12, 12:22 AM ET), each on
  an idle box (load ≤ 1.0, steal 0). Against the 10-07 figures perf-check failed every wall and compile row (+51–61 %
  wall, +18–27 % compile; box speed, the bytes identical) and one memory row that is not the box (N = 14 +7.0 % RSS,
  the October-artifact figure the heavy tier had never re-based — confirmed above as an artifact change). Re-based, not
  ratcheted, under the standing rulings of 2026-10-04 ("Baselines now set from hatch-box medians so the gate
  holds on all boxes") and 2026-10-06 ("accept the jumps, re-baseline — do not hunt the slowdown"): each bound the
  higher of the two heavy runs' medians — hello 36 ms / 26.3 MB / compile 1,714 ms; nqueen N = 12 2,423 ms / 50.9 MB; N
  = 13 13,376 ms / 200.8 MB; N = 14 81,843 ms / 1,272.9 MB; nqueen compile 1,826 ms; thresholds unchanged; N = 15 stays
  a tracked crash (rc 134), its new failure recorded. perf-check then passes on all three runs and on a fresh heavy run
  (a fresh `perf-check --tier heavy`, 1:32–1:43 AM ET: every row ok — N = 12 −4.7 %, N = 13 +3.8 %, N = 14 85,096 ms
  +4.0 %, peak RSS within 0.2–5 % below — and under `slow-wasmtime` the gate still fires, FAIL (6), as PERF-DISCIPLINE
  item 10 requires). Raw: `perf-history/2026-10/run-perf/`.

## Named regressions (follow-up work — none fixed here)

1. **The numeric-tower routing boxes every arithmetic result in user code** (`b1973a4`, UP1 A2 slice 3). Repro:
   `vs compile perf-history/2026-10/probes/box_big.vs && wasmtime run … box_big.wasm 4000000` — 700 ms, 146 MB on BASE's
   bake vs 50 ms, 23.5 MB on `f87257fc`; nqueen N = 14 1.47× slower and 3.4× the memory. Measured above.
2. **No reclamation inside a run.** Every box that misses the caches is retained until exit (32.3 B per boxed `inc`):
   nqueen's RSS tracks its work and reaches the slab ceiling at N = 15. Pre-dates the routing (10-03's artifact: 1,187
   MB at N = 14). Repro: `box_big` at 1M / 2M / 4M (53.9 / 84.8 / 146.3 MB).
3. **matmul and nqueen N = 15 hit the 2 GiB slab** (rc 134; `perf/KNOWN-ISSUES.md` #1 and #6).
4. **N = 14 memory +7.0–7.3 % over October** (1,270–1,273 vs 1,186.6 MB, same box) and **+38 % run time** over October's
   artifact (82.8 vs 60.0 s) — the net of the 10-05 memory gain and the routing.
5. **The residual ~37× run-time gap** that the routing does not explain (`f87257fc` vs VSv1 at N = 14): boxed array
   stores past 4,095 and out-of-line `aget`/`aset` calls (17 per loop body) are the measured candidates. Measured: an
   `aget` + `aset` pair costs 90–123 ns (`probes/arr_small.vs`).
6. **Compile is a separate 1.7–3.8 s step** per program (VSv1: tens of ms inside the run). Of hello's 1.70 s, 1.04 s is
   the builder's own start (`count`).
7. **The April regressions** (bedcov 2.16×, xduce_st 4.58×) remain properties of VSv1; VSv2 cannot run either yet.

## Expected next pass

Re-run this work's pass after the pending work merges (the coordinator's integration): `perf/inventory`, then
`perf-check --tier heavy`, then `compare.py` over `compare.tsv` and `diag.py` — the same box class, alternating. Not
chased here.

## Provenance

- **Measured here, this session (2026-10-07 11:21 PM – 2026-10-08 1:47 AM ET), this box:** every number in
  "Does it run today", "Same-box results", "Where VSv2 is slower", "The two April pre-wasm regressions" and "This box".
  Raw rows: `perf-history/2026-10/{run-perf,compare,diag,receipts}/`; the tables are rendered from them by
  `perf-history/2026-10/tables.py`.
- **Read from the code (static, not timed):** the nq-solve call counts (wasm2wat of the two builds), the numeric-tower
  path `n_arith` → `mk_lng` → `cbox_i32`, the 4,096 table and 64K hash cache in `cbox_i32`, and `b1973a4` as the
  routing's origin (`git log -S`, verified absent from `f87257fc`'s corpus `c1b40f2e3` and present in BASE).
- **They report:** the survey's columns (its own box, pass 2 / pass 1), and the 10-07 collation box's figures.
- **Not measured:** which landing between 10-03 and 10-05 cut nqueen's memory 3×; a sampled time profile of VSv2 (the
  wasmtime guest profiler writes nothing for a program that leaves through `proc_exit`, and a timeout trap does not
  flush it either — tried); VSv2 on the seven VSv1-only benchmarks.
- **Not attempted:** fixing anything; editing any benchmark (sudoku's 10-05 edit predates this work).

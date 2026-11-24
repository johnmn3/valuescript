# Perf history of the 9 GREEN benchmarks: then vs now

**Question:** for the 9 benchmarks that compiled GREEN in `VS-PORTABILITY-SURVEY.md`, what did they measure
historically, what do they measure now, and how do the two compare?

**Answer (measured on one box, 2026-10-03):**

1. **None of the 9 runs to completion on today's artifact**, on either execution path. Eight stop on a named run-time
   trip within 0.05 s. nqueen computes correctly up to N = 14 but runs out of slab memory at its default N = 15.
2. **nqueen is the only one that can be timed today** (with a smaller N). Today's wasm wins where startup dominates:
   0.025 s to start vs 0.476 s for the April runtime, and 14× faster at N = 9. It loses badly where work dominates:
   **1.9× slower at N = 12, 8.2× at N = 13, 18.9× at N = 14**, and no result at N = 15. Its memory grows with the work
   done (1.19 GB at N = 14, about 1.97 GB at the N = 15 trap) where the April runtime stays at about 138 MB.
3. **The historical numbers are real.** Each historical runtime, rebuilt at its own commit and run here, reproduces
   its recorded numbers: the 04-27 trunk within 6% on nqueen, matmul, sudoku and startup; the 04-14 `9579d90bd` xduce_st
   (2,339 ms best vs 2,590 recorded); the 04-15 `f5c4e4282` nqueen (9.03 s vs 9.05 s).
4. **Two regressions already happened in April, before the wasm port.** Same box, same benchmark source:
   **bedcov 2.05× slower** from 04-15 (`f5c4e4282`, 17.4 s) to 04-27 (`1b37d45e`, 35.8 s), and **xduce_st about 5× slower**
   from 04-14 (`9579d90bd`, median `ms=` 2,504) to 04-27 (median 12,628). April's two "timeouts" (bedcov 30 s, router
   120 s) were caps shorter than the runs: they complete in 35.8 s and 127.3 s.

## Setup

|                        |                                                                                                                                                                                                                                                                                                                 |
| ---------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Box                    | Intel(R) Xeon(R) Processor @ 2.10GHz, 4 CPUs, 15 GiB, Linux 6.18. The same CPU class as the 2026-04-27 snapshot ("Intel Xeon @ 2.10 GHz, 4 logical cores")                                                                                                                                                      |
| Same program?          | Yes. The 9 `.vs` sources at the base are byte-identical to `1b37d45e:bench/`, and the plb2 and xduce_st sources are byte-identical to the `.vlj` files at `f5c4e4282` and `9579d90bd` (blob hashes compared)                                                                                                    |
| **today**: linked wasm | the survey's `<stem>.wasm` (base `438fb16d9`, artifact sha256 `2188b86b…`), run as `wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir <data>::/ <stem>.wasm [N]` (wasmtime 45.0.1). The builder's own `run` verb (boot interpreter) was probed too                  |
| **04-27**: April trunk | `1b37d45e` (the 2026-04-27 snapshot's own trunk) in a scratch worktree, `npm ci --omit=dev --ignore-scripts`, run as `node bin/valuescript.js bench/<file>.vs [args]` on Node v24.21.0 (April used v24.15.0)                                                                                                    |
| **04-15** runtime      | `f5c4e4282` (the commit whose message records the full-size plb2 numbers), `valscript/`, `npm ci --ignore-scripts`, run as `node bin/valjean.js bench/plb2/<algo>.vlj [N]`                                                                                                                                      |
| **04-14** runtime      | `9579d90bd` (the commit whose message records xduce_st 50k = 2.59 s), run as `node bin/valjean.js bench/1brc/xduce_st.vlj <file>`                                                                                                                                                                               |
| Vanilla Node           | the plb2 JavaScript originals the repo carried from `530ecab02` (04-14) to `136ea4ab7` (04-15), copied to scratch, `node <algo>.js N`                                                                                                                                                                           |
| Inputs                 | 1brc files from `vs/bench/1brc/generate.js` (50k, 1M and 10k rows) in a scratch data dir. That dir is preopened as the wasm guest's `/` so the hard-coded `/tmp/...` paths resolve                                                                                                                              |
| Runner                 | `perf-history/measure.py`: one job at a time, 3 reps (5 for startup; pass 3 alternates runtimes 5 × 1), stopping after a failed rep or one over 60 s. Wall via `perf_counter`, CPU via `getrusage`. Raw rows are in `perf-history/pass{1,2,3}.jsonl`, medians in `pass{1,2,3}_summary.tsv`                      |
| Passes                 | **Pass 2 (primary, below)** ran on an idle box, 6:41 to 6:56 PM ET; pass 3 ran 6:56 to 6:58 PM ET. Pass 1 (5:33 to 5:47 PM ET) ran while research agents were active (load up to 3.9). It is kept as a cross-check: the two passes agree within about 10%, except auto_bench (pass 1 was 14% slower under load) |

## Does it run today?

Linked `.wasm`, one probe each (`perf-history/probe-linked.log`; stderr in `perf-history/probe-stderr/`). The failures
were identical in passes 1 and 2:

| benchmark                 |  rc | what stops it                                                                                                                                                                                                                                                                             |
| ------------------------- | --: | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| plb2/matmul               |   1 | `RUN-TRIP form 2 /`: `(/ 1.0 n n)` (line 6). Variadic `/` is called by name, and the linked program has only `TRIP!/`                                                                                                                                                                     |
| plb2/nqueen               | 134 | at the default N = 15: `wasm unreachable` after 62 to 70 s in `user/nq-solve → vs.core/prog--zero? → vs.core/prog--number-zero? → program/prog:vs.core/rt-num`, at 1,970 MB RSS (see Memory). **N ≤ 14 completes with correct answers** (92, 352, 724, 2680, 14200, 73712, 365596)        |
| plb2/sudoku               |   1 | `RUN-TRIP form 6 js/Math.floor`                                                                                                                                                                                                                                                           |
| plb2/bedcov               |   1 | `RUN-TRIP form 10 js/Math.imul`                                                                                                                                                                                                                                                           |
| plb2/auto_bench           |   1 | prints its first header, then `RUN-TRIP form 3 js/Date.now`                                                                                                                                                                                                                               |
| router_bench              |   1 | prints `Node: #object[fn]` for `js/process.version`, then `RUN-TRIP form 13 vs.http.router/router`. The require was never compiled in: the namespace lives in the parent's `src/vs/stdlib/http/router.vs`, and `vs-wasm-leg`'s `lib_chain` skips a source missing under `vs/src` silently |
| 1brc/xduce_st             |   1 | `RUN-TRIP form 11 user/file-mmap`                                                                                                                                                                                                                                                         |
| 1brc/bench_xduce          |   1 | `RUN-TRIP form 15 user/file-bytes`                                                                                                                                                                                                                                                        |
| 1brc/test_parallel_simple |   1 | `RUN-TRIP form 1 user/file-bytes`                                                                                                                                                                                                                                                         |

The builder's `run` verb (`vs-wasm-leg run <file>`, the boot interpreter) is worse. All 9 trap with `wasm unreachable`
within 0.4 to 0.8 s, inside `interpreter/eval-all` at unnamed internals (functions 4718/4719/4721), with no `RUN-TRIP`
name (`perf-history/probe-interpreter.log`). auto_bench prints its first `println` first, so simple forms evaluate.

Two of the 9 never worked on the 04-27 runtime either. **bench_xduce** fails with `Error: Expected iterable, got
object: [object Promise]` in `transduce` (`runtime.js:877`). **test_parallel_simple** exits 0 but prints `lines: {}`
instead of a line count (the same `{}` symptom the 04-27 snapshot recorded for `bench_parallel.vs`).

## Same-box results (pass 2; median wall, seconds)

| benchmark · params                                            | vanilla Node |       04-14 `9579d90b` | 04-15 `f5c4e428` |                   04-27 `1b37d45e` |     **today** (linked wasm) | recorded historically                               |
| ------------------------------------------------------------- | -----------: | ---------------------: | ---------------: | ---------------------------------: | --------------------------: | --------------------------------------------------- |
| startup (`hello`)                                             |        0.063 |                        |                  |                              0.476 |                   **0.025** | 04-27: `hello_world.clj` 454 ms                     |
| nqueen N=12                                                   |        0.095 |                        |            0.689 |                              0.546 |                       1.064 | 04-14 #149 `--quick` n=12: 1.461 s                  |
| nqueen N=13                                                   |        0.245 |                        |            0.883 |                              0.740 |                       6.073 |                                                     |
| nqueen N=14                                                   |        1.130 |                        |            1.985 |                              1.942 |                      36.647 |                                                     |
| nqueen N=15 (default)                                         |        6.582 |                        |            9.033 |                              8.861 | **trap** at 61.9 s (rc 134) | 04-15: 9.05 s · 04-27: 8,699 ms                     |
| matmul N=1500 (default)                                       |        3.774 |                        |            4.187 |                              4.077 |    **trips** (rc 1, 0.03 s) | 04-15: 5.36 s · 04-27: 4,313 ms                     |
| sudoku N=200 (default)                                        |        6.511 |                        |           11.687 |                             13.650 |            **trips** (rc 1) | 04-15: 14.66 s · 04-27: 13,249 ms                   |
| bedcov N=1,000,000 (default)                                  |        3.807 |                        |           17.417 |                             35.769 |            **trips** (rc 1) | 04-15: 19.48 s · 04-27: TIMED_OUT_30S               |
| auto_bench (built-in sizes; total)                            |              |                        |                  |                             35.488 |            **trips** (rc 1) | 04-15: ratios only (below)                          |
| router_bench (18 × (2 s + 5 s))                               |              |                        |                  |                    127.340 (1 rep) |            **trips** (rc 1) | 04-10: ~6.6K ops/sec · 04-27: TIMED_OUT_120S        |
| xduce_st 50k rows: program `ms=` (pass 3, 5 alternating runs) |              | **2,504** (best 2,339) |                  |               12,628 (best 10,439) |            **trips** (rc 1) | 04-14 `9579d90bd`: 2,590 best of 3                  |
| bench_xduce 1M rows, 2 workers                                |              |                        |                  |         fails (`[object Promise]`) |            **trips** (rc 1) | 04-13: 9.4 to 13.2 s at 5k on a pre-rewrite version |
| test_parallel_simple 10k rows                                 |              |                        |                  | 0.457, broken output (`lines: {}`) |            **trips** (rc 1) | never timed                                         |
| compile (today's pipeline), nqueen / matmul                   |              |                        |                  |                                    |      0.544 / 0.573 (pass 1) |                                                     |

nqueen at small N (pass 1; vanilla / 04-27 / today): N=9 0.059 / 0.488 / **0.034** · N=10 0.062 / 0.490 / 0.064 ·
N=11 0.071 / 0.508 / 0.230.

Program-reported numbers from the 04-27 runtime (`perf-history/stdout/`):

- **router_bench**, ops/sec: Small (5 routes) 25,475 to 36,331 · Medium (52) 20,483 to 24,560 · Large (202) 17,631
  to 21,710. That is 2.7 to 5.5× the 04-10 record (~6.6K ops/sec per route-set size; JIT on Node v22, machine not stated).
- **auto_bench**, auto>> vs `->>` speedup:

  | lane                      | 04-27 runtime, this box | 04-15 recorded |
  | ------------------------- | ----------------------: | -------------: |
  | Bench 1 (39 ms vs 14 ms)  |                    2.8× |           2.6× |
  | Bench 2 (4 ms vs 3 ms)    |                    1.3× |           7.3× |
  | Bench 3 (20 ms vs 10 ms)  |                    2.0× |           2.9× |
  | Bench 5 (144 ms vs 92 ms) |                    1.6× |           2.0× |

  Bench 4 (mapcat) takes 9.1 s on `->>`, 10.6 s on x>> and 12.1 s on auto>>, so auto>> is _slower_ there. 04-15
  recorded no number for that lane, and Bench 4 dominates the 35 s total.

## How it compares

- **Historical numbers reproduce on this box**, so this box is a fair stand-in for the April sandbox:
  - 04-27 runtime: nqueen 8.86 s vs 8.70 recorded (+1.9%), matmul 4.08 vs 4.31 (−5.5%), sudoku 13.65 vs 13.25
    (+3.0%), startup 0.476 vs 0.454 (+4.8%).
  - 04-15 runtime: nqueen 9.03 vs 9.05 (−0.2%). matmul, sudoku and bedcov run 11 to 22% faster here than its own
    commit recorded (machine not stated there).
  - 04-14 runtime: xduce_st best 2,339 ms vs 2,590 recorded.
- **Regressions between historical commits** (same box, same source, side by side):

  | benchmark              | earlier runtime | 04-27 runtime |           change |
  | ---------------------- | --------------: | ------------: | ---------------: |
  | bedcov                 | 17.42 s (04-15) |       35.77 s | **2.05× slower** |
  | xduce_st, median `ms=` |   2,504 (04-14) |        12,628 |  **5.0× slower** |
  | sudoku                 | 11.69 s (04-15) |       13.65 s |     1.17× slower |
  | nqueen                 |  9.03 s (04-15) |        8.86 s |             flat |
  | matmul                 |  4.19 s (04-15) |        4.08 s |             flat |

  The April "timeouts" were these slowdowns meeting short caps.
- **Today vs the last working runtime (04-27):** today runs **none** of the 9 benchmarks to completion as written.
  Measured where it can be (nqueen with a smaller N, the same program and box): today is faster up to N = 11, where
  the 04-27 runtime's ~0.45 s Node+JIT startup dominates. It is 1.9× slower at N = 12, 8.2× at 13 and 18.9× at 14,
  and it cannot finish the benchmark's own default size.
- **The April runtime vs vanilla Node** (the native floor): 1.35× on nqueen N = 15, 1.08× on matmul, 2.10× on sudoku,
  9.40× on bedcov. Today's wasm on nqueen N = 14: 32× vanilla Node.

## Memory: why nqueen falls behind and then traps

Per-process peak RSS via `os.wait4` (`perf-history/rss.log`; one run each):

| nqueen N |                     today: peak RSS |    wall | 04-27 runtime: peak RSS |   wall |
| -------: | ----------------------------------: | ------: | ----------------------: | -----: |
|       11 |                             26.9 MB |  0.27 s |                         |        |
|       12 |                             48.9 MB |  1.05 s |                         |        |
|       13 |                            201.2 MB |  6.10 s |                         |        |
|       14 |                          1,189.5 MB | 40.23 s |                139.1 MB | 1.83 s |
|       15 | **1,969.7 MB at the trap** (rc 134) | 67.86 s |                137.6 MB | 8.87 s |

The program's live data is four N-element arrays and a counter. Today's wasm grows memory in step with the work
done (×4 to ×6 per N, like the solution count), and N=15 dies at about 1.97 GB. That is the slab's documented ceiling
(`vs-wasm-leg`: "the slab cannot pass 32,768 pages (2 GiB; its offsets are signed i32)"). The 04-27 runtime stays
flat at about 138 MB.

_Inference, not verified:_ the loop allocates (for example boxing intermediate numbers) and nothing is reclaimed
during the run. The growing heap makes each step slower (pass-2 wall time grows ×5.7 from N=12 to 13 and ×6.0 from 13 to 14,
against ×5.2 and ×5.0 more solutions). At the 2 GiB ceiling an allocation fails, and `rt-num` then
traps on what it reads back.

## History (verified)

Six finders searched history in different ways: file history across renames, result-doc history, commit messages,
ledgers, GitHub PRs, and all 1,100+ fetched branch tips. A completeness critic then ran nine bounded checks and found
no unsearched source. Three adversarial verifiers re-opened every cited source and tried to refute each number. Of
119 records, they **confirmed 91, corrected 9 and refuted 19**. The refuted ones were projections, ratios for unnamed
workloads, a different interpreter (`valjean-fast`) and QuickJS-sandbox router numbers measured on a hand-written JS
router. Full records with verbatim quotes and source refs are in `perf-history/history-verified.json`; the raw finder
output is in `perf-history/history-raw-unverified.json`. Times are ET. "Machine not stated" means the source names no
machine.

| benchmark                 | verified history (oldest → newest)                                                                                                                                                                                                                                                                                                            | best comparable baseline                                         |
| ------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------- |
| plb2/nqueen               | 04-14 PR johnmn3/atom.broker#149 (`530ecab02`), `--quick` n=12: **1.461 s** vs vanilla Node 0.180 s · 04-14 `b33636788`: 32.7 → **10.3 s** (n not stated) · 04-14 `7995d6dc5`: "1.38x faster" · 04-15 `f5c4e4282` n=15: **9.05 s** · 04-27 `1b37d45e` n=15: **8,699 ms** (Xeon 2.10 GHz ×4)                                                   | 04-27, 8,699 ms (same machine class, same source, `vs <file>`)   |
| plb2/matmul               | 04-14 #149 n=500: **4.457 s** vs Node 0.397 s · 04-14 `7995d6dc5`: "2.12x faster" · 04-15 `ab868bf2b`: auto-ns wrap "11.5x SLOWER" (experimental) · 04-15 `f5c4e4282` n=1500: **5.36 s** · 04-27 n=1500: **4,313 ms**                                                                                                                         | 04-27, 4,313 ms                                                  |
| plb2/sudoku               | 04-14 #149 n=10×20: **5.691 s** vs Node 0.556 s · 04-14 `b33636788`: 66 → **22 s** (n not stated) · 04-15 `220e4d05f` changed the source by one line · 04-15 `f5c4e4282` n=200: **14.66 s** · 04-27 n=200: **13,249 ms**                                                                                                                      | 04-27, 13,249 ms                                                 |
| plb2/bedcov               | 04-14 #149 n=100k: **5.284 s** vs Node 0.519 s · 04-15 `f5c4e4282` n=1M: **19.48 s** (the only completed full-size run) · 04-27 n=1M: **TIMED_OUT_30S**                                                                                                                                                                                       | 04-15, 19.48 s (machine not stated)                              |
| plb2/auto_bench           | 04-15 `162c734ea` (only recorded run): auto>> vs `->>` speedups **2.6×** (map+filter+reduce), **7.3×** (deep pipeline), **2.9×** (sort break), **2.0×** (10× repeated). No raw ms, no machine                                                                                                                                                 | ratios only                                                      |
| router_bench              | 04-10 `0ec063d22` (JIT on Node v22, standard runtime): **~6.6K / 6.7K / 6.6K ops/sec** (Small / Medium / Large) · 04-10 `32b65d243`/`b0c5d0f34` via the `baremetal_compare.js` harness: ~7,000 standard, ~56,000 baremetal without crypto, ~6,500,000 baremetal with the cache proxy (a different execution path) · 04-27: **TIMED_OUT_120S** | 04-10 per-route-set ops/sec (machine "this machine", not stated) |
| 1brc/xduce_st             | all on 04-14 (vlj CLI on Node), 50k rows: 120s+ → 20.7 → 13.5 → 6.9 → 5.80 → 2.65 s · `9579d90bd` (source byte-identical to today): **50k 2.59 s** best of 3 (5k 0.32 / 20k 1.06 / 100k 5.06 / 250k 23.4 s) · PR #146 post-merge spot check `1944c83b0`: 50k **1.9 s** · never run after 04-14                                                | 04-14 `9579d90bd`, 2.59 s (best of 3)                            |
| 1brc/bench_xduce          | 04-13 `5697ed9d5` 5k: **13.2 s** (16.7 s before chunking) · `2207bbb39` 5k: **9.4 s**. Both are pre-rewrite versions; the transduce rewrite `c3672585c` was never timed · 04-27: NOT_RUN_BUDGET                                                                                                                                               | none comparable                                                  |
| 1brc/test_parallel_simple | never timed (a probe-only smoke test since `5276f374a`, 04-12)                                                                                                                                                                                                                                                                                | none                                                             |

`HIGH_WATER.json`, the repo's regression-watch file, was created on 04-27 with `best_ms: null` for every one of these
benchmarks, and it is still all null at the base. It holds no history.

## Provenance

- **Verified here, this session (2026-10-03):** every number under "Does it run today", "Same-box results", "How it
  compares" and "Memory": run probes 5:27 PM ET, pass 1 5:33 to 5:47 PM ET, the memory check about 5:50 PM ET, pass 2
  6:41 to 6:56 PM ET, pass 3 6:56 to 6:58 PM ET. Raw rows are in `perf-history/`.
- **Quoted from history:** the "recorded historically" column and the History section. Each figure was confirmed
  against its source by an adversarial verifier; see `perf-history/history-verified.json` for the verbatim quote and
  ref of each.
- **Inference:** the allocation and non-reclamation explanation of the nqueen memory growth and the N = 15 trap.
- **Not attempted:** porting or editing any benchmark to get past its trip. Every timing is of the unmodified program
  (nqueen's N comes from its own `*command-line-args*`).

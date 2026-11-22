# bench/ — Inventory + survey

Plan #21.12 Phase A. Catalogues every script under `bench/`,
its purpose, status on trunk (`@312686f0` baseline), baseline
reference, and the input data it needs.

**Generated:** 2026-04-27.
**Branch:**.
**Trunk SHA at survey:** `312686f0`.

**Amended 2026-07-28** (step-6 wave-1 residuals sweep): seven rows
naming files that no longer exist were removed from the tables below.
They are recorded with their deletion commits in
[Removed since survey](#removed-since-survey) — the tables are the
live inventory, that section is the audit trail.

## Status legend

- **✓** — boots & runs end-to-end against trunk under standard
  Node 24, no extra setup, completes in expected wall-clock.
- **needs-data** — runs once you generate the input file
  (one-shot setup; data file is gitignored).
- **needs-runtime** — needs an external runtime on PATH
  (`bb`, `nbb`, `squint`, `clojure`, `java`) — the script itself
  is fine.
- **needs-checkout** — needs a sibling repo cloned (e.g.
  `bddicken/languages`).
- **probe-only** — exploratory spike / debugging probe, not a
  perf bench in the high-water-mark sense. Excluded from
  `bench/run.mjs`.
- **vs-cli** — driven by the `vs` CLI on PATH (`/opt/node24/bin/vs`
  in this image). Marked here because it's the most common
  driver and skipping it makes the bench unrunnable.

Status reflects **whether the script can be invoked**, not
whether the *numbers it produces* meet expectations. Number
plausibility is Phase B's job.

## Reference baselines used

For each bench category, the published / external reference point
the high-water-mark wants to track against:

| Category                  | Reference baseline                                                  |
|---------------------------|---------------------------------------------------------------------|
| 1brc, 1B rows             | Java reference ~1–2 s · Rust optimized ~1–3 s · JVM Clojure ~80 s   |
| 1brc, ≤100 M rows         | Node naive `baseline.js` (in-tree) — establishes the floor         |
| plb2 (matmul/nqueen/sudoku/bedcov) | plb2 vanilla JavaScript reference (in-tree alongside `.vs`) |
| kostya (json/primes/...)  | kostya/benchmarks Xeon E-2236 results, normalized via stock JS local |
| languages                 | bddicken/languages — Babashka, Python 3.12, Ruby 3.3                 |
| router                    | ruuter `BENCHMARKS.md` — JVM ~9.8M, CLJS ~1.3M, BB ~1.1M, Jank ~962K |
| slab allocator            | self-baseline; track ops/sec across commits (no external reference)  |
| cross-runtime startup     | bb ~10–20 ms, nbb ~200–500 ms, squint ~50–100 ms, clj cold ~1–3 s   |

All wall-clock numbers are CPU-relative; see `HIGH_WATER.json`
metadata for the assumed environment fingerprint.

## Top-level harness + helpers

| File                        | Purpose                                                                | Driver  | Status      | Baseline       |
|-----------------------------|------------------------------------------------------------------------|---------|-------------|----------------|
| `harness.js`                | Lightweight library: warmup + measured iters, hrtime ns precision     | library | ✓           | self           |
| `_tier_opts.js`             | Helper: `VS_TIER` env knob (flat / heap / tiered) for slab tier mode  | library | ✓           | n/a            |
| `programs.js`               | Clojure source strings shared by `cross_runtime.js`                   | library | ✓           | n/a            |
| `run.mjs`                   | Phase C: regression-detection runner. `run / check / seed / threshold-set / list` over `HIGH_WATER.json` | node | ✓ | self (harness) |

These are not benches. They are dependencies — `bench/run.mjs`
imports `harness.js`'s API.

## Top-level benches

| File                          | Purpose                                                                          | Driver | Status                              | Baseline ref            |
|-------------------------------|----------------------------------------------------------------------------------|--------|-------------------------------------|-------------------------|
| `baremetal_compare.js`        | router_bench.vs through baremetal vs full-runtime mode                          | node   | ✓                                   | self (modes A/B)        |
| `bench_vs_compare.mjs`        | Drives `bench_vs_surface.mjs` under both vs/js + vs/wasm backends sequentially  | node   | ✓                                   | self (cross-backend)    |
| `bench_vs_surface.mjs`        | Same V.* surface API across vs/js + vs/wasm; flips via `VS_USE_KERNEL_SLAB=1`   | node   | ✓                                   | self (cross-backend)    |
| `calibrate_gas.js`            | Per-builtin gas calibration: ns/gas across HAMT/vector/list ops                 | node   | ✓                                   | self                    |
| `cross_runtime.js`            | Cross-runtime startup + eval shootout (ValueScript vs bb/nbb/squint/clj)            | node   | needs-runtime (`bb` ✓; nbb/squint missing) | bb ~15ms, clj ~1–3s |
| `mem_access_bench.js`         | SAB vs mmap vs ArrayBuffer read/write/CAS/contention costs                      | node   | ✓                                   | self                    |
| `micro.js`                    | Internal microbench suite: collection ops + reduce/map/filter/atom ops          | node   | ✓                                   | self                    |
| `persistence.js`              | Cold vs warm mmap-slab startup; key VS differentiator                           | node   | ✓                                   | self (cold/warm ratio)  |
| `sandbox_fast.js`             | Like `sandbox_nocrypt.js` but with baremetal runtime (cached `$ns`)             | node   | ✓                                   | self                    |
| `sandbox_nocrypt.js`          | router_bench.vs with normal proxy, slab encryption disabled                     | node   | ✓                                   | self                    |
| `shared_mem_inject.js`        | Spike: SAB-backed `WebAssembly.Memory` injected into stock quickjs-emscripten   | node   | probe-only                          | n/a                     |
| `shared_mem_real.js`          | Real custom QuickJS WASM build with imported SAB memory                         | node   | ✓ (needs `wasm-build/dist/quickjs-shared.js` — present) | self            |
| `shared_mem_spike.js`         | Spike: bulk-copy slab into QJS arraybuffer vs bridge-call reads                 | node   | probe-only                          | n/a                     |
| `slab_contention_bench.js`    | Multi-worker SAB contention via atom shared-data flow                           | node   | ✓                                   | self                    |
| `slab_types_bench.js`         | Native JS vs SlabObject vs SlabStruct vs Eve vs SlabArray/Map/Set (read/write) | node   | ✓                                   | self (5+ lanes)         |
| `startup_breakdown.js`        | Detailed phase-by-phase startup timing (import, init, slab, IR, JIT)            | node   | ✓                                   | self                    |
| `startup_profile.js`          | Hierarchical startup profile with percentage bars, SAB + mmap variants          | node   | ✓                                   | self                    |
| `router_bench.vs`             | The router workload: 5 / 52 / 202 routes, ops/sec                               | vs-cli | ✓                                   | ruuter (JVM ~9.8M ops/s) |
| `run_all.sh`                  | Convenience wrapper to run a curated subset                                     | bash   | ✓                                   | n/a                     |

**Probe-only** = exploratory/spike, not a perf bench.
Excluded from `bench/run.mjs` regression watch.

## bench/1brc/ — 1 Billion Row Challenge

The canonical "is this language fast enough" benchmark. Per the
plan, we publish numbers at 1M / 10M / 100M / 1B rows.

**Generating input data:**

```bash
node bench/1brc/generate.js --rows 1000000   --output /tmp/m1.txt   #   ~13 MB
node bench/1brc/generate.js --rows 10000000  --output /tmp/m10.txt  #  ~130 MB
node bench/1brc/generate.js --rows 100000000 --output /tmp/m100.txt # ~1.3 GB
node bench/1brc/generate.js --rows 1000000000 --output /tmp/m1b.txt # ~13 GB
```

`stations.js` ships in-tree (413 cities). `generate.js` is
deterministic when seeded; it isn't seeded today (see decision
point — to be locked down by Phase B if seeding is needed for
reproducibility).

| File                          | Purpose                                                                | Driver  | Status                | Baseline ref                       |
|-------------------------------|------------------------------------------------------------------------|---------|-----------------------|------------------------------------|
| `generate.js`                 | Generator: Wikipedia-derived station list, normal-distribution temps  | node    | ✓                     | n/a (data tool)                    |
| `stations.js`                 | 413 station names + mean temps                                        | library | ✓                     | n/a                                |
| `reference.js`                | Provably correct, intentionally slow `split('\n') + parseFloat`        | node    | needs-data            | n/a (correctness oracle)           |
| `baseline.js`                 | Naive single-thread JS Map; readFileSync + byte-walk                   | node    | needs-data            | self (the floor)                   |
| `parallel.js`                 | Worker-thread parallel mmap; one Map per worker, merge in main         | node    | needs-data            | self (the parallel JS work)        |
| `parallel_fast.js`            | Optimized parallel: open-addressing table, byte-only hashing           | node    | needs-data            | self (Node parallel ceiling)       |
| `parallel_swar.js`            | parallel_fast + SWAR semicolon detection + branchless temp parse       | node    | needs-data            | self (Node parallel SOTA)          |
| `auto_1brc.vs`                | VS idiomatic Clojure (->> map filter reduce); auto-transducify         | vs-cli  | needs-data            | matches `baseline.js`              |
| `solution.vs`                 | VS flat hash-table via deftype + typed-array (sequential)              | vs-cli  | needs-data            | self (VS sequential)               |
| `solution_parallel.vs`        | VS thread-future, JS arrays for hash table (workers don't carry deftype) | vs-cli | needs-data            | self (VS parallel v0)              |
| `solution_slab.vs`            | VS slab-native: deftype + typed-array hash table, int-array sums      | vs-cli  | needs-data            | self (VS parallel v1)              |
| `bench_parallel.vs`           | VS parallel — configurable worker count, JS-array hash table          | vs-cli  | needs-data            | self                               |
| `bench_parallel_v1.vs`        | VS parallel — early v of `bench_parallel.vs` with `v/int-array` sums  | vs-cli  | needs-data            | self                               |
| `bench_parallel_v2.vs`        | VS parallel — deftype Slot, typed-array table, hydrate from slab      | vs-cli  | needs-data            | self                               |
| `bench_parallel_slab.vs`      | VS parallel — full slab variant of bench_parallel_v2                  | vs-cli  | needs-data            | self                               |
| `bench_xduce.vs`              | VS transducer fold — chunked seq of [name temp] → reduce into transient | vs-cli | needs-data            | self                               |
| `xduce_st.vs`                 | Single-thread transducer fold                                          | vs-cli  | needs-data            | self                               |
| `xduce_par.vs`                | Parallel transducer via thread-pmap                                    | vs-cli  | needs-data            | self                               |
| `test_future.vs`              | Smoke test for `thread-future`                                         | vs-cli  | probe-only            | n/a                                |
| `test_parallel_simple.vs`     | Smoke test for parallel chunk processing                               | vs-cli  | probe-only            | n/a                                |
| `test_parallel_2w.vs`         | Smoke test: 2 workers, smaller-scale validation                        | vs-cli  | probe-only            | n/a                                |

**Phase B's must-runs at 1M / 10M / 100M / 1B:**
`baseline.js`, `auto_1brc.vs`, `parallel_fast.js`, `bench_parallel.vs`.
The other variants get measured at 1M and 10M only — Phase B records
their numbers but doesn't push to 1B.

**Decision: 1B-row timeout** = 30 minutes wall-clock per impl. If
an impl doesn't finish, RESULTS records `TIMED_OUT_30M` rather than
silently skipping.

## bench/plb2/ — plb2 suite (compute-bound)

Four canonical compute-bound microbenchmarks. The reference impl
is `plb2/src/javascript/<name>.js` upstream — `bench/plb2/run.sh`
runs both Node vanilla + ValueScript variants and reports wall-clock
side-by-side.

| File                  | Purpose                                                       | Driver  | Status     | Baseline ref                                |
|-----------------------|---------------------------------------------------------------|---------|------------|---------------------------------------------|
| `matmul.vs`           | 1500×1500 Float64 matmul; row-major flat layout              | vs-cli  | ✓          | plb2 vanilla JS reference                   |
| `nqueen.vs`           | N-Queens with bitwise backtracking                            | vs-cli  | ✓          | plb2 vanilla JS reference                   |
| `sudoku.vs`           | Hard-puzzle Kudoku exact-cover                                | vs-cli  | ✓          | plb2 vanilla JS reference                   |
| `bedcov.vs`           | Implicit interval tree; overlap + coverage on int arrays     | vs-cli  | ✓          | plb2 vanilla JS reference                   |
| `auto_bench.vs`       | `->> vs x>> vs auto>>` — auto-transducify vs explicit        | vs-cli  | ✓          | self (3 lanes)                              |
| `run.sh`              | Driver: runs Node vanilla + VS, prints side-by-side          | bash    | ✓          | n/a                                         |

**Standard input sizes** (locked in by the .vs source):
matmul=1500, nqueen=15, sudoku=24-puzzle batch, bedcov=N=1M intervals.

## bench/kostya/ — kostya/benchmarks (40+ language shootout)

5 workloads from `kostya/benchmarks` (2.9K stars). ValueScript entries
exist for all 5; `compare.js` normalizes against the reference Xeon
E-2236 results from upstream.

**Generating input data:**

```bash
node bench/kostya/generate_data.js   # writes /tmp/1.json (63.2 MB as generated 2026-11-20; the "~115 MB" figure in older docs describes the Ruby generator's formatting)
```

| File                  | Purpose                                                              | Driver  | Status                          | Baseline ref           |
|-----------------------|----------------------------------------------------------------------|---------|---------------------------------|------------------------|
| `generate_data.js`    | Produces /tmp/1.json — 524,288 coord objects                         | node    | ✓                               | n/a (data tool)        |
| `base64.js`           | Encode + decode a 128 KB buffer × 8192 iters via Node Buffer        | node    | ✓                               | upstream stock JS      |
| `brainfuck.js`        | Brainfuck interpreter, Int32Array tape (uses `bench/kostya/data/bench.b`) | node | ✓                               | upstream stock JS      |
| `json.js`             | Parse + aggregate 524,288 objects in heap / slab / typed modes       | node    | needs-data                      | upstream stock JS      |
| `matmul.js`           | NxN Float64 matmul; flat row-major Float64Array                      | node    | ✓                               | upstream stock JS      |
| `primes.js`           | Atkin sieve to 5,000,000 + trie of decimal reprs                    | node    | ✓                               | upstream stock JS      |
| `compare.js`          | Generates ecosystem comparison vs upstream reference                 | node    | needs-data (json), runs the lot | upstream Xeon E-2236   |
| `run_all.js`          | Standalone runner; wall-clock + peak RSS per bench                  | node    | needs-data (json) for json mode | n/a (driver)           |
| `data/bench.b`        | Brainfuck source program input                                       | data    | ✓ (in tree)                     | n/a                    |

**Honest note** (per `kostya/json.js` docstring): the slab mode of
the json bench is currently ~100× slower than heap mode due to per-
object HAMT construction overhead. That is a known optimization
target, not a regression. RESULTS will record both heap + slab
numbers; HIGH_WATER tracks the heap path as the canonical ValueScript
entry and the slab path as a separate watch line.

**Restoration note (2026-11-20, lane bench/language-suites-port):**
`json.js` and `primes.js` were missing from this tree (and from the
atom.broker checkout) although this inventory listed them. Restored
byte-for-byte from atom.broker history (last live at bb18e8e35088,
2026-09-11; deleted 2026-10-03 in ba91dce910ea "retire the JS-host
modules"), with one port: their slab modes imported the retired
JS-host boot artifacts, so the substrate import is now lazy and slab
mode reports the retirement instead of crashing at load. Heap/typed
modes run and verify (see RESULTS-2026-11-20.md). Slab modes of both
files are BLOCKED on the retired substrate (STATUS.md finding F1).

## bench/slab/ — Structured allocator microbenches

Internal slab allocator throughput. No external reference — these
are self-baseline (track ops/sec across commits).

| File                       | Purpose                                                                | Driver | Status | Baseline ref         |
|----------------------------|------------------------------------------------------------------------|--------|--------|----------------------|
| `bench_alloc_single.js`    | Single-thread alloc/free hot loop on a plain-SAB structured slab     | node   | ✓      | self                 |
| `bench_alloc_mixed.js`     | Mixed-size alloc/free 60/40 across the 16 size classes               | node   | ✓      | self                 |
| `bench_sio_read.js`        | sio2ReadI32 zero-allocation hot path on pre-built BlockAddr           | node   | ✓      | self                 |
| `bench_all.js`             | Driver: runs all three sequentially                                  | node   | ✓      | n/a                  |

These run quickly (≤30 s each at default sizes), so they're CI-fast-path
candidates for Phase D.

## bench/languages/ — bddicken/languages cross-language

Cross-language benchmarks vs Babashka, Python 3.12, Ruby 3.3.
Already-published RESULTS.md numbers are reproduced here for
context (Linux x86_64, Node v24.14.1):

| Bench         | ValueScript ms | Python 3.12 | Ruby 3.3 | Babashka  |
|---------------|-----------:|------------:|---------:|----------:|
| Fibonacci(37) |        260 |       2,531 |    2,153 |    12,570 |
| Loops 10k×10k |        262 |       5,031 |    5,586 |     8,328 |
| Levenshtein   |        668 |      11,024 |    5,881 |    44,910 |

`compare.sh` and `run.sh` need an external `bddicken/languages`
checkout (commonly `/tmp/languages` or `../languages`).

| File              | Purpose                                                              | Driver | Status                                    | Baseline ref                |
|-------------------|----------------------------------------------------------------------|--------|-------------------------------------------|-----------------------------|
| `fibonacci.clj`   | fib(37) recursive                                                    | vs-cli | ✓                                         | bddicken Python 3.12 / Ruby |
| `loops.clj`       | 10k × 10k array mutation with random offset                          | vs-cli | ✓                                         | bddicken Python / Ruby      |
| `levenshtein.clj` | Wagner-Fischer pairwise edit distance over 71-word list             | vs-cli | ✓                                         | bddicken Python / Ruby      |
| `hello_world.clj` | Startup floor                                                        | vs-cli | ✓                                         | self                        |
| `benchmark.clj`   | Shared harness: `bench-run` measures iters in N ms                  | library| ✓                                         | n/a                         |
| `compare.sh`      | Drives ValueScript vs bb / Python / Ruby                                 | bash   | needs-checkout (`bddicken/languages`)    | n/a (driver)                |
| `run.sh`          | Drives ValueScript alone via the bddicken harness                        | bash   | needs-checkout                            | n/a (driver)                |
| `setup.sh`        | Installs ValueScript entries into a bddicken/languages checkout          | bash   | needs-checkout                            | n/a (driver)                |
| `RESULTS.md`      | Published numbers (last updated pre-#21.12)                          | doc    | ✓                                         | n/a                         |
| `ANALYSIS.md`     | V8-profile-based explanation of why ValueScript is slower than Python    | doc    | ✓                                         | n/a                         |

## test/ — bench-related tests already in tree

These are the existing perf gates / bench tests; Phase A doesn't
touch them, but lists them so the close-out tracking knows what's
already counted in the kernel test gate.

| File                              | Purpose                                                               |
|-----------------------------------|-----------------------------------------------------------------------|
| `test/bench/alloc_throughput_bench.js` | Slab alloc throughput gate                                       |
| `test/bench/cloud_contention_test.js`  | Multi-worker cloud contention                                    |
| `test/jit_perf_gate.vs`           | JIT correctness + perf gate                                          |
| `test/kernel_arity_bench.mjs`     | Per-call FN_CALL dispatch latency (Plan #21.2 Phase F follow-up)     |
| `test/kernel_pool_pmap_bench.mjs` | Pool pmap throughput                                                  |

## Removed since survey

Rows deleted from the tables above because the file no longer exists.
Recorded 2026-07-28 by the step-6 wave-1 residuals sweep. Every row
was verified missing on disk, then attributed with
`git log --diff-filter=D -1 --format='%h %ad %s' --date=short -- <path>`.

| File (was listed in)             | Deleted by  | Date       | Deleting commit's subject                             |
|----------------------------------|-------------|------------|-------------------------------------------------------|
| `full_slab_reader_bench.js` (top-level benches) | `3451e263` | 2026-07-28 | sandbox tranche-B: delete the dead QuickJS sandbox chain (1,691 lines) |
| `router_bench_sandbox.js` (top-level benches)   | `3451e263` | 2026-07-28 | sandbox tranche-B: delete the dead QuickJS sandbox chain (1,691 lines) |
| `sandbox_bench.js` (top-level benches)          | `3451e263` | 2026-07-28 | sandbox tranche-B: delete the dead QuickJS sandbox chain (1,691 lines) |
| `sandbox_comparison.js` (top-level benches)     | `3451e263` | 2026-07-28 | sandbox tranche-B: delete the dead QuickJS sandbox chain (1,691 lines) |
| `sandbox_shared_mem.js` (top-level benches)     | `4d7185ee` | 2026-07-28 | step-6 wave-1 sandbox-tranche-A (2/2)                 |
| `slab_reader_bench.js` (top-level benches)      | `4d7185ee` | 2026-07-28 | step-6 wave-1 sandbox-tranche-A (2/2)                 |
| `test/bench/cloud_large_scale_test.js` (test/)  | `338b8f43` | 2026-07-24 | Z6-a: retire test-only net/stdlib surface             |
| `shared_mem_inject.js` (top-level benches)      | `d89ee972` | 2026-10-19 | vs-js-purge: remove the two dead QuickJS bench spikes |
| `shared_mem_spike.js` (top-level benches)       | `d89ee972` | 2026-10-19 | vs-js-purge: remove the two dead QuickJS bench spikes |

**Provenance note.** Six of the seven are wave-1 sandbox deletions
(`4d7185ee` tranche A, `3451e263` tranche B). The seventh —
`test/bench/cloud_large_scale_test.js` — is **not** wave 1: it went in
`338b8f43` (Z6-a, 2026-07-24), four days earlier, and had gone
unrecorded here since. It is fixed in the same pass because the row was
factually false, not because wave 1 caused it.

The two rows the step-6 unit ledger flagged for this sweep (`:82`,
`:87` at the pre-edit line numbering) are `sandbox_shared_mem.js` and
`slab_reader_bench.js` — both confirmed missing. The other five were
found by sweeping every backticked path in every table, not just the
flagged pair.

**Not fixed here, and why.** Nine surviving benches carry `✓` but have
at least one unresolvable relative import — `bench/baremetal_compare.js`,
`micro.js`, `sandbox_fast.js`, `sandbox_nocrypt.js`,
`phase_h_knc_bench.mjs`, `phase_h_occupancy_soak.mjs` all import
`../src/vs/runtime.js`, which was **renamed** in `f5ff8a70`
(rt-shrink-rename S2), plus `calibrate_gas.js` →
`../src/vs/kernel/{extensions,lambda}.js` and `bench/slab/*` →
the pre-split tree's `src/vs/eve/thread_alloc_v2.js`, which have no deletion commit at
those paths at all. That staleness **predates wave 1** and is a
different repair; re-verifying those `✓` statuses needs the benches
actually run (they need input data and external runtimes). Recorded
here so the next session doesn't re-derive it. Also unlisted, as additions
rather than staleness: `phase_h_knc_bench.mjs`,
`phase_h_occupancy_soak.mjs`, `run_phase_h_bench.sh`.

**QuickJS rows still stand, on a drifted lockfile.** The three surviving
QuickJS-adjacent rows (`shared_mem_inject.js`, `shared_mem_real.js`,
`shared_mem_spike.js`) keep their statuses: `wasm-build/dist/quickjs-shared.js`
is present (18,069 bytes) and `quickjs-emscripten@0.32.0` is installed.
But `grep -n quickjs package.json` → **rc=1**: the dependency is gone from
`package.json` entirely (`optionalDependencies` key absent), while
`package-lock.json`'s root block still declares
`"optionalDependencies": {"quickjs-emscripten": "^0.32.0"}`. So `npm ci`
restores it and these rows stay runnable, but a lockfile regeneration
would drop it and silently break them. Lockfile drift is out of scope for
this sweep — flagged, not fixed.

## Phase A out-of-scope

These are explicitly **not** included in the high-water-mark watch:

- Anything tagged `probe-only` above (spikes, smoke tests).
- The two `data/bench.b`-style fixture files.
- `_tier_opts.js`, `harness.js`, `programs.js`, `stations.js`,
  `benchmark.clj` — libraries, not benches.
- `compare.js` / `run_all.js` / `run.sh` / `compare.sh` /
  `setup.sh` — drivers, not benches; Phase C's `bench/run.mjs`
  replaces some of them.

## Cross-reference: which benches feed into HIGH_WATER

Phase C seeds `HIGH_WATER.json` from these specifically (with
per-input-size variants where relevant):

```
1brc.baseline.js.{1M,10M,100M,1B}
1brc.parallel_fast.js.{1M,10M,100M,1B}
1brc.auto_1brc.vs.{1M,10M,100M,1B}
1brc.bench_parallel.vs.{1M,10M,100M,1B}
1brc.solution.vs.{1M,10M}
1brc.solution_slab.vs.{1M,10M}
1brc.bench_xduce.vs.{1M,10M}
plb2.matmul.vs / plb2.nqueen.vs / plb2.sudoku.vs / plb2.bedcov.vs
kostya.json.heap / kostya.json.slab / kostya.json.typed
kostya.brainfuck / kostya.matmul / kostya.primes.heap / kostya.primes.slab / kostya.base64
slab.bench_alloc_single / slab.bench_alloc_mixed / slab.bench_sio_read
languages.fibonacci / languages.loops / languages.levenshtein / languages.hello_world
router.small / router.medium / router.large
micro.collections / micro.atom / micro.reduce / micro.transducer
bench_vs_surface.vs/js / bench_vs_surface.vs/wasm
```

Total: ~50 watched lines, each with a per-bench threshold tunable
in `HIGH_WATER.json`.


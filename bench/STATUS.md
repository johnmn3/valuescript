# Language-suites port — lane STATUS

Lane: `bench/language-suites-port` on johnmn3/valuescript.
Base: origin main `5e76f093be3b86c6c994615e6aa7397a98d56a5a` (re-verified by
`git ls-remote` at lane start, 2026-11-20 ~01:05 ET — matches dispatch pin, main had not moved).
Worktree: `~/workspace/bench-lane/vs` (fresh clone; shared clones untouched).
Toolchain on PATH for all runs: node v24.22.1, wasmtime 45.0.1 (`/home/hatch/.local/bin`),
repo launcher `bin/vs` → `scripts/vs-wasm-leg --cli`. Current CLI shape:
`vs run <file> [args…]` (args bound to `*command-line-args*`).

## Census (2026-11-20, against spring list in atom.broker `vs/bench/INVENTORY.md`, 2026-04-27)

| Suite     | Spring list                                                                                                      | On valuescript main @5e76f093be          | State                                |
| --------- | ---------------------------------------------------------------------------------------------------------------- | ---------------------------------------- | ------------------------------------ |
| plb2      | matmul, nqueen, sudoku, bedcov, auto_bench, run.sh                                                               | all present                              | complete; run.sh drifted (see below) |
| kostya    | base64, brainfuck, json, matmul, primes, generate_data, compare, run_all, README, data/                          | json.js, primes.js MISSING; rest present | restore owed                         |
| languages | fibonacci, loops, levenshtein, hello_world, benchmark.clj, run.sh, setup.sh, compare.sh, RESULTS.md, ANALYSIS.md | all present                              | complete; run.sh drifted (see below) |

Restore provenance for kostya json.js/primes.js: absent from the atom.broker
working tree, absent from valuescript history (bench tree arrived in one seed
commit `040cea4ba5` "valuescript seed: vs/ tree from atom.broker release/vs"),
and atom.broker history walk in the shared clone fails on missing objects
(partial clone: `Could not read 5398cbde…` / `d2451323…`). Surviving spec of
both files: kostya README (interfaces + modes) and run_all.js (invocations).
Reconstruction in the exact shape of the surviving entries (base64.js /
matmul.js / brainfuck.js) is the fallback if no historical copy surfaces.

## Drift found so far (measured, at pin above)

- `bench/plb2/run.sh` invokes `node bin/valuescript.js` — that launcher no
  longer exists (now `bin/vs`). It also references vanilla JS references
  `bench/plb2/{nqueen,matmul,sudoku,bedcov}.js` that are NOT in the tree
  (spring inventory claimed them in-tree; they are absent in both repos'
  current trees).
- `bench/languages/run.sh` requires a `valuescript` executable on PATH
  (npm-link era) and an external bddicken/languages checkout; the bench
  programs themselves are plain `.clj` run through the VS CLI.

## Findings

- **F1 — kostya slab substrate retired (measured).** json.js/primes.js slab
  modes import `src/vs/core_surface_boot_artifact.mjs` +
  `core_host_boot_artifact.mjs` (JS-host Eve HAMT surface). Those modules
  were retired in atom.broker `ba91dce910ea` (2026-10-03, "retire the
  JS-host modules") and do not exist in present-day VS (no `.mjs` under
  `src/vs/`). Not a bench bug and not worked around: the restored files
  load the substrate lazily; slab mode exits 1 printing this blocker.
  Provenance: valuescript @5e76f093be tree census + atom.broker API
  history for both files (last live at bb18e8e35088, 2026-09-11).
- **F2 — VS matmul scaling (measured, local box).** plb2 matmul.vs:
  n=100 correct in 51.50s (compile-dominated); n=500 did not finish in
  240s (rc=124) while vanilla JS does 500 in 2.85s. Compile-vs-run split
  not yet isolated; full-size (1500) runs are venue-owed regardless.
- **F3 — VS DEFECT (measured, reproduced at miniature): nested `#()`
  anonymous-fn literals break.** `#( ... #(* % %) ... )` throws
  `clojure.lang.ArityException "Wrong number of args (0) passed to a fn"`.
  Repro at the pin (valuescript @5e76f093be + lane, wasmtime 45.0.1):
  auto_bench.vs bench 2 dies with this throw (bench 1, no nesting, runs;
  benches 3–4 nest too, bench 5 doesn't but is unreachable). Miniature
  repro: bench-2 pipelines wrapped in `#(...)` with nested `#(* % %)`
  fail at n=100 in ALL THREE modes (plain ->> included — not a
  transducer issue); the same pipelines un-nested pass (1540), and with
  the inner fn spelled `(fn [x] (* x x))` pass (1540). Discriminator =
  the nested `#()` literal itself. NOT worked around in bench code:
  auto_bench is left as written and carries this finding.
- **F4 — bedcov splitmix32 rode JS int32 coercions (bench bug, fixed).**
  The spring body's `(+ a 0x9e3779b9)` / `unchecked-multiply-int` relied
  on JS-host `| 0` / Math.imul wrapping; under VS 64-bit long semantics
  the stream diverged (coverage 235219 vs JS 245283 at n=1000, measured).
  Fixed in the bench: values kept as unsigned 32-bit longs (mask after
  add/multiply). VS core `sort` was separately verified correct AND
  stable at the pin (miniature), so the .sort→core-sort port stands;
  the RNG port's value check (expect 245283 at n=1000) is J-owed (local
  re-run timed out under load, rc=124 — inconclusive, not a failure).

## Per-bench state

Full numbers: `bench/RESULTS-2026-11-20.md`. All numbers are this loaded
local box (1.5 shared CPUs, load 4–16), compile+run wall for VS.

- languages/hello_world — RUNNING (cold 11m33.9s wall / warm 10.28s, rc=0).
- languages/fibonacci, loops, levenshtein — local runs INCONCLUSIVE
  (240s timeouts under load 10–17, compile starved — not bench verdicts);
  settled by the J sitting (filed 2026-11-20).
- plb2/nqueen — RUNNING, correct vs JS at 8 (92) and 12 (14200).
- plb2/matmul — RUNNING at 100 (correct vs JS); 500 NOT COMPLETED (F2).
- plb2/sudoku — RUNNING, PORTED (.join→str/join): output md5 identical to
  the JS reference at n=1 (b8917893…, 40 lines, rc=0).
- plb2/bedcov — PORTED (.sort→core sort; splitmix32 int32 discipline F4):
  runs rc=0; value check J-owed (see F4).
- plb2/auto_bench — PARTIAL: bench 1 RUNNING (all 3 modes agree,
  2500000000); benches 2–4 BLOCKED by VS defect F3; bench 5 unreachable.
- kostya/base64, brainfuck, matmul(500,1500), primes heap, json typed,
  json heap — RUNNING, all self-/cross-verified (see RESULTS).
- kostya/json slab, primes slab — BLOCKED (F1).
- jolt suite — IMPORTED (61 benches @ jolt f4e82fc8, -main entry port);
  hello RUNNING (rc=0); fib local run inconclusive (load timeout);
  the full set is settled by the J sitting.
- geomean harness — BUILT (bench/geomean/: registry + sitting + report,
  cohost agreement-gated shape); first full sitting runs on J.
- Drivers ported: plb2/run.sh, languages/{run,compare,setup}.sh.
- J sitting: bench/geomean/j-sitting.sh (full sizes + geomean sitting),
  filed via the job agent 2026-11-20 — job
  `20261120T070821-jobagent-language-suites-port-vs-bench-full`, routed to
  venue j, submitted 02:08 ET (sha256 read-back verified in ~/j-queue on
  J). **Queue-stall rule invoked 02:23 ET:** the J queue has not moved —
  its one "running" entry (20261116T172052, eve-host-replication) is a
  zombie: log 37 bytes, untouched since Nov 16 17:21, while J idles at
  load 0.58 (verified via sshj). Re-queued as job `20261120T072858…`
  (venue_pref any, 02:29 ET); the router scored J highest again (j=0.60,
  mailbox venues 0.00) and submitted the second copy to J too. Both
  copies sit in ~/j-queue/inbox on J behind the Nov 19 job and the
  zombie. When either lands: results in ~/bench-sitting-J/ on the
  executing box (the re-queue's stdout also carries geomean-report.md +
  times.txt); the lane collects and banks them, labelled by box. The
  zombie is the job agent's to reap — flagged to the coordinator in the
  lane's final report.

## Perf lane — quick smoke and the first runtime wins (2026-11-22, this cloud box, ET)

The quick smoke (`bench/geomean/quick-smoke.sh`, `quick-compare.py`) is VS-only: plb2 nqueen, matmul, sudoku,
bedcov (compile+run wall) and jolt fib, transients (self-timed). The kostya entries are out — every one is
`node bench/kostya/<x>.js`, no VS on its path, so the "kostya ×0.66" above measures Node. A before/after compares VS
ms against VS ms, never ratios (the plb2 reference is re-timed every sitting).

| landing                               | change                                                                   | measured                                                                                                                                                                                                                    |
| ------------------------------------- | ------------------------------------------------------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| CP15 (`cbb4d14fac`, builder 59fb28bf) | wide int-box table (-1024..65535 permanent) + tally lost-update fix      | VS-ms delta 0.990 vs CP14 over 5 rows — flat; nqueen's masks pass 65,535, so 11,530 → 11,435 ms                                                                                                                             |
| CP16 (`bbf0b1b482`, builder 3535c2e5) | THE BIT DOOR: a bit op over an untyped operand (an `aget`) stays unboxed | VS-ms delta **0.889** vs CP15 over 6 rows, back to back; the three benches with bit ops nqueen 0.86 · sudoku 0.87 · bedcov 0.90; the three without (matmul 1.11, fib 0.62, transients 1.07) are this box's run-to-run noise |

Mechanism (CP16): an `aget`'s answer has no static type, so the bit ops over it went to the boxed num-* rows and
boxed the loop's accumulator; the door unboxes an INT32 operand inline (anything else through num-bnot, the row's own
value and exceptions). Probe b2 (5M-step aget + bit-or loop): loop 2.65 s → 0.81 s over startup.

Where the time still is (measured): `vs run` startup + compile is 2.3–4 s of every plb2 wall (nqueen n=1 4.2 s of its
10.4 s); an `aget`/`aset` crossing is ~0.2–0.5 µs; `+`/`inc` over an untyped operand still take the generic rows (a
bit op forces a Long, arithmetic does not — a Double is legal there). Open: pkt_a2_numbers_test walls at its 60 s
compile bound on CP15 and CP16 alike (pre-existing).

### CP18 (wave 3 without F2, builder a1e26109) — quick smoke against CP17, same box, fresh runs (compile + run)

VS-ms delta **0.906** over 6 (matmul 0.36 — 8,059 -> 2,930 ms; nqueen 1.01, fib 1.06, transients 1.09, bedcov 1.12,
sudoku 1.16; load ~2). Land SPEED-GATE 0.98 (6.36 vs 6.52 s, under the landing and heavy locks). vanilla_main v500k hash
9259dd6c5f124c92 at 1 and 4 workers, fold 26-31 ms. matmul 200 peak RSS 572 MB (CP17 540); matmul 500 still traps at
2,024 MB — F2, the release fix it needs, was taken out of CP18 (its read floor cost the speed gate 1.12-1.13, attributed in
specs/fold-fix/cohost-parfuse/cp8/cp18-attr/) and lands at CP19 on its own gate.

### CP17 (wave 2, builder 9556c54e) — quick smoke against CP16, same box, fresh runs (compile + run)

VS-ms delta 0.959 over 6 (transients 0.74, bedcov 0.87, sudoku 1.00, nqueen 1.03, matmul 1.05, fib 1.14 — fib and the
nqueen/matmul rows inside this box's run-to-run noise). The runtime wins show WARM: nqueen 12 with the aget/aset inline
3,182 ms against 5,418 ms with it off (VS_F3j=0), the same CP17 pair, cached mesh runs. A FRESH run's wall is now
dominated by the first run's compile + the mesh link (nqueen fresh 9.3 s vs warm 3.2 s): the build's cost, which plan
item G (the build as the library compiling itself) targets.

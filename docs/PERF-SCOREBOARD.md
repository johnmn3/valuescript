# PERF-SCOREBOARD — Perf-C

Perf seat's scoreboard on the new stack. One row per inherited item, each with the claim as it was left, the number
re-measured here, and a verdict. A number without its receipt is not on this board.

- **Base:** `perfc/base` = integration `claude/zealous-lamport-t99phl` @ `9c8cd101530a7775335d9b72e726eb58833d9148`
  plus the four wave branches not yet landed, merged read-only, no conflict: `bazel-w6-prep` (2893454ed1),
  `bazel-w7-jar-caps` (eeac2792a8), `bazel-w7-jvm-runner` (e2a6e87a95), `bazel-w7-invs-runner` (8c7e66e97e).
  Already in integration: `bazel-w4-landing-preview`, `bazel-w4-drift-tree`, `bazel-linker-latency`, `bazel-cap-p1`.
- **Machine:** session box `vm`, 4 cores Intel Xeon 2.10 GHz, 15 GB; wasmtime 45.0.1. Load 0.2–1.0 during every run
  below (the `uptime` line heads each log).
- **Receipts:** `valuescript@ebbdac9e7:bench/perfc/runs-2026-11-30/*.txt`, probes `valuescript@ebbdac9e7:bench/perfc/fuse_rows.vs`, `valuescript@ebbdac9e7:bench/perfc/source_rows.vs`.
- **Same-day baseline (2026-12-07, main 8062c6b678):** native ×9.0 · wasmtime ×12.9 · 31/31 — `docs/perf-research/BASELINE-2026-12-07.md`, receipt `docs/receipts/scoreboard-2026-12-07.txt`. The rows below are the board as it was left; this page is not rewritten.
- **Run count:** each ROW is 5 timed repetitions in one process (median, min–max), allocations from a sixth; one
  process per arm so far. The three-process receipt is owed on every row a unit moves (before and after).
- **Execution point of the rows below:** the wasmtime leg, one thread (`VS_ENGINE=wasmtime VS_WORKERS=1 bin/vs run
  <probe> 100000 5`). The native front and the C embedder were not built on this box when these ran; the multi-thread
  rows are marked pending, not guessed.

## 0. Headline (2026-11-30, 3:28 AM ET)

**On the shipped default, PAR costs every fused reduce 30–400× — at one worker and at four.** Unit 1
(`perfc/par-seed` @ abcef4b9dd, landing request posted) removes it. ns an element, shipped pair → the unit's probe
pair, default switches:

| row                                        | 1 worker, n = 100,000 (3 processes a side) | 4 workers, n = 2,000,000 (1 process a side) |
| ------------------------------------------ | ------------------------------------------ | ------------------------------------------- |
| `(reduce + 0 (map f (range n)))`           | 1,528.9 → 11.5 (133×)                      | 1,842 → 11.6 (159×)                         |
| map → filter → map → `reduce +`            | 847.2 → 12.5 (68×)                         | 909 → 12.4 (73×)                            |
| `(count (filter even? (map f (range n))))` | 436.0 → 13.3 (33×)                         | 450 → 6.3 (71×)                             |
| `(reduce max 0 (map f (range n)))`         | 1,010.6 → 10.0 (101×)                      | 1,254 → 16.5 (76×)                          |
| a stage closing over a let local           | 710.6 → 10.3 (69×)                         | 874 → 18.7 (47×)                            |
| `(transduce xf + 0 (range n))`             | 294.9 → 1.8 (164×)                         | 485 → 2.4 (202×)                            |

Allocations an element go to 0 on each. The relink bar holds on the unit's dev image (p95 215.0 · 221.3 · 215.8 ms,
gate ≤ 250). Details §6, §8. Next behind it: the vector source (§7), where a fused chain is still ~1,160–3,600 ns
an element and four workers make it slower.

## 1. Findings that change the board (2026-11-30, 1:21–1:31 AM ET)

**CORRECTION 1 — the fuse-ab rows do not hold on the shipped default; the discriminator is `VS_PAR`.**
Perf-B measured the F1 rows (pairs 16–21, 2026-11-27 07:04–11:57 AM ET) on `perfb/fuse-ab` trees that did not yet
carry PAR. PAR entered the analyzer with the collation `13d3e4e7b19` ("par-carry sources", 2026-11-27 8:46 AM ET, in
CP33). PAR is on unless `VS_PAR=0` (`analyzer.vs` `par-on?`) and wraps every F1 site whose steps are pure. Its
sequential arm hands F1 the site with the seed bound to a let temp (`par-emit`: `seq-init` = `pi`), and a let temp
is no rung value (macros.vs THE LITERAL SEED IN PLACE): the accumulator is boxed on every update. Perf-B fixed the
same defect in C9's rerun (analyzer.vs THE LITERAL SEED IN THE RERUN, 706 → 13.8 ns); `par-emit` never got it.
The committed museum never saw it: `test/perf/museum/results.tsv` holds only builder `a1e26109` (CP18, 2026-11-24).

ns an element, median (allocations an element), n = 100,000:

| row                                             | all fusion off | default (PAR on, F6 on) | `VS_F6=0` | `VS_PAR=0` | `VS_PAR=0 VS_F6=0` |
| ----------------------------------------------- | -------------: | ----------------------: | --------: | ---------: | -----------------: |
| hand loop (floor)                               |            1.1 |                     1.9 |       1.3 |        1.8 |                1.0 |
| `(reduce + 0 (map f (range n)))`                |    6,692 (7.1) |            1,529 (2.69) | 738 (1.34) |  13.3 (0) |            1.3 (0) |
| map → filter → map → `reduce +`                 |  11,020 (11.6) |              847 (1.92) | 462 (0.97) |  14.6 (0) |           11.9 (0) |
| `(count (filter even? (map f (range n))))`      |    7,876 (6.8) |              431 (0.67) | 443 (0.67) |  14.5 (0) |           11.7 (0) |
| `->> … count`                                   |    4,783 (4.7) |              449 (0.67) | 379 (0.67) |  14.6 (0) |           11.2 (0) |
| `(first (filter p (map f …)))`                  |    6,452 (6.3) |              640 (1.34) | 469 (1.35) | 452 (1.34) |         457 (1.34) |
| `(some p (map f …))`                            |    5,375 (5.8) |            1,051 (3.35) | 1,331 (3.35) | 897 (2.0) |        1,214 (2.0) |
| mapcat → map → `reduce +` (per input element)   |  82,409 (104.5) |          26,586 (28.7) | 26,597 (28.7) | 30,130 (28.7) |    28,422 (28.7) |
| mapcat → filter                                 |  90,747 (99.1) |           25,323 (27.0) | 24,011 (27.0) | 28,246 (27.0) |    24,908 (27.0) |
| take-while                                      |  24,571 (26.4) |              901 (1.69) | 833 (1.69) | 183 (0.34) |         150 (0.34) |
| take                                            |  23,402 (26.8) |                 3.3 (0) |   2.2 (0) |    3.5 (0) |            2.5 (0) |
| map-indexed                                     |    8,222 (7.6) |              917 (1.67) | 840 (1.67) |   4.1 (0) |            2.0 (0) |
| a stage closing over a let local                |    6,613 (6.3) |              634 (1.21) | 398 (0.67) |  20.4 (0) |            1.7 (0) |
| a stage reading a parameter                     |    7,669 (7.1) |            1,110 (2.69) | 770 (1.34) |  20.8 (0) |            1.6 (0) |
| `(transduce (comp (map f) (filter even?)) + 0)` |    3,672 (3.6) |              295 (0.67) | 415 (0.67) |   3.7 (0) |            2.1 (0) |
| `(reduce + 0 (sequence xf (range n)))`          |    4,041 (4.7) |              800 (1.21) | 1,133 (1.21) | 14.8 (0) |           13.4 (0) |
| `(reduce max 0 (map f (range n)))`              |    6,601 (5.8) |              859 (1.34) | 443 (0.34) |  14.2 (0) |            2.2 (0) |
| `(count (into [] xf (range n)))`                |    2,753 (3.1) |              902 (0.80) | 1,039 (0.80) | 1,209 (0.80) |      1,019 (0.80) |

Rows from take-while down in the `VS_PAR=0` column overlapped the next job's compile for a few seconds; their spread
is in the log.

**FINDING 2 — a vector source is ~300× a range source, fused or not** (`source_rows.vs`, `VS_PAR=0 VS_F6=0`, so F1
alone): `(reduce + 0 (map f SRC))` over a range held in place / as a parameter / in a let local 3.8 / 3.3 / 3.4 ns
and 0 allocations; over a **vector parameter 1,159 ns and 1.69 allocations**; a hand `loop` over `(nth v i)` 960 ns
and 1.69; plain `(reduce + 0 v)` 1,574 / 2.34; plain `(reduce + 0 r)` over a range parameter 2,102 / 3.64. The
museum's fused probes are range-fed; a program's data is a vector. Not yet attributed (the `nth` read, or the
generic add its untyped answer forces): a unit's step 1.

## 2. The inherited items

| # | item (as Perf-B left it)                                                                 | re-measured on perfc/base                                                                                   | verdict |
| - | ---------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------- | ------- |
| 1 | `b7f4a9a952` mapcat fused ≈2×: 75,814 / 80.9 → 38,977 / 34.5 ns / allocs an input element | 82,409 / 104.5 → 26,586 / 28.7 (3.1×), the same with PAR off                                                 | **holds** |
| 2 | `5d7573ccf7` THE SINKS: count 12,355 → 17.7 (≈870×); first 9,230 → 27.8 (≈300×); some 8,994 → 1,028 (8.5×) | count 7,876 → **431** default, 14.5 with `VS_PAR=0`; first 6,452 → **452–640 in every arm**; some 5,375 → 897–1,331 | count **regressed** (CORRECTION 1); first **does not reproduce** (its stage closes over a parameter here — discriminator not yet isolated); some **holds** |
| 3 | `cf7c5b3990` take-while, counted steps (take 15.2, map-indexed 16.4), plain-source gate   | take 3.3; map-indexed **917** default, 4.1 PAR off; take-while **901** default, 150–183 PAR off (0.34 allocs) | take **holds**; map-indexed, take-while **regressed** (CORRECTION 1); take-while still 75× the floor with PAR off |
| 4 | `16bf3754a4` closures over locals at the hand loop (15.4 ns / 0)                          | **634** default; 20.4 `VS_PAR=0`; 1.7 F1 alone                                                              | **regressed** (CORRECTION 1) |
| 5 | `fa4ca389a3` parfuse on the shipped emission: 1.6–1.9× at 4 workers                       | pending: needs the embedder and the mesh on this box                                                        | not yet measured |
| 6 | open: the parameter read by a C9 site's inline rerun, 2,494 vs 15 ns                      | 1,110 default; 20.8 `VS_PAR=0`; 1.6 F1 alone — the same ratio as a let local                                | **phantom as framed**: the parameter is not the discriminator on this stack, PAR's seed is |
| 7 | open: mapcat's inner walk is the 1,152-B small vector (C11)                               | 28.7 allocations an input element in every fused arm                                                         | **holds** (open); `grok/static-binding-vecs-z` is live on binding sites, not this one |
| 8 | `perfb/c9-codes` @ 026765bd25: C9 fused slice for count (code 8) and associative rf (code 0); 4 workers count 1,737 → 6.2, max 1,666 → 5.9–8.4 | in integration (ancestor). One thread: C9 costs 13–19 ns over F1 alone (20.8 vs 1.6); 4 workers pending      | on the stack; 4-worker number not yet measured |
| 9 | `perfb/native-pwrite` @ 6080714d5a: native `vs run --workers N` ran on one thread         | in integration (ancestor); thread count pending the native build here                                        | on the stack; not yet measured |
| 10 | `perfb/mesh-c9` @ dcc71f873f: every `vs run` multi-threaded; eve executor under `vs run`; eve deref by `:vs-type` | in integration (ancestor)                                                                                    | on the stack; not yet measured |
| 11 | `perfb/collate` @ fdb2aac8dc                                                             | in integration (ancestor); `perfb/fuse-ab`'s one commit beyond it (6ced27f816) is patch-identical to b791f61798, in integration | on the stack |
| 12 | `perfb/eve-prune-wip` @ 4835f18601: link only the eve a program reaches (552 of 7,693 records, 3.2%) | 1 commit, 2 source files, not in integration; unverified by its own word                                     | **not on the stack** |
| 13 | `binary-finish` @ 30d3dc7c8c: bar (ii) ≈5.9×, NOT MET                                     | 11 commits, not in integration                                                                               | **not on the stack** |
| 14 | museum 67/67 (on cf7c5b3990, Perf-B's box)                                               | the tree's `results.tsv` holds CP18 only; the base set on this tip pending (it runs `VS_F6=0`, PAR on)       | not yet measured; its allocation columns will show CORRECTION 1 |
| 15 | linker latency: p95 160.3 ms accepted (gate ≤ 250 ms, every edit < 1,000 ms)             | pending the embedder and native host on this box                                                             | not yet measured |
| 16 | jar execution point: in-VS (`invs_runner_test` 39/0)                                     | pending                                                                                                      | not yet measured |
| 17 | jar execution point: wasmtime                                                            | every row of §1 ran here                                                                                     | measured (§1) |
| 18 | jar execution point: JVM (endive JIT warm 339 ms vs interpreter 12,720 ms, fib)           | pending; needs endive from Maven Central                                                                     | not yet measured |

## 3. Perf work found outside integration (carried or dropped by its numbers, not yet re-measured)

`git merge-base --is-ancestor <tip> 9c8cd10153`, 2026-11-30:

| branch                                   | beyond integration            | what                                                                 |
| ---------------------------------------- | ----------------------------- | -------------------------------------------------------------------- |
| `grok/zero-heap-z` 4d88f78f7d (11-30)    | 19 commits, analyzer.vs       | ZH: the Goose ownership method (owned seed grows in place); live seat |
| `grok/static-binding-vecs-z` 7d32250a2c (11-30) | 8, analyzer.vs         | SBV: no vector for a literal at a binding site; live seat             |
| `grok/fast-lines-z` b29fd01598 (11-30)   | 6, 4 source files             | native UTF-8 validity row; live seat                                  |
| `grok/keyed-state-z` 93dbd565bb (11-26)  | 48, 2 source files            | record_bodies 204.01 → 24.00 allocs a unit                            |
| `grok/transducers-rewrite-z` 061efc2b58 (11-27) | 7, 2 source files      | Profile B: the macro walker (injest shape) as a first-class route     |
| `grok/transducers-zhsp-z` c9c11b6fe4 (11-27) | 3, 2 source files         | release-under-linearity for the chunked-loop walk                     |
| `perfb/line-view` b35ff40b0b (11-26)     | 2, core + interop             | U2.2: `line-seq` as a view over a line cursor; flip refused at its pin |
| `d3-quota` 271d44773f (11-24)            | 1, core.vs                    | a view's mapcat stops at the quota; unproven on a pair                |
| `grok/par-carry-z`, `grok/main-perf-z`, `perf-eval-all` | evaluation trees | superseded by the collation, to confirm                              |
| `perfb/tatwd-attribution` 4de930e95c     | 1 doc                         | TATWD attribution ledger                                              |

In integration already: `grok/transducers-z` (Profile A, the analyzer route), `lane-m/vs-struct-value`,
`perfb/lazy-bare`, `perfb/lazy-carry`, `perfb/int-door`, `perfb/d59-enqueue`.

## 4. The plans this board answers to

- TATWD: `docs/transducers-from-the-ground-up.md` (§5 the design, §7 units U0–U6, the D3 bars, the 2026-11-22
  rulings: the new chunk chain, the hook retired, auto-parallel by the analyzer's proof and a run-time split).
- Laziness as a view (U2.2): `valuescript@ebbdac9e7:bench/runs-2026-11-06/u2/u2.2-plan/PLAN.md`; `perfb/line-view`.
- Zero-heap, the Goose method: `valuescript@ebbdac9e7:specs/fold-fix/zeroheap/README.md` (built: the owned seed; not built: data stacks,
  which need a ruling under memory-model rule 12).
- THE VIEW, deftype's third construction: `docs/binary-native.md` §5.2, phase B2; bar (ii) on `binary-finish`.
- Parfuse: `valuescript@ebbdac9e7:specs/par/PROGRESS.md` (PAR), analyzer.vs F6 C9; both profiles in `valuescript@ebbdac9e7:specs/transducers/PROGRESS.md`
  (operator, 2026-11-26: maintain both, marry later).
- The museum: `test/perf/museum/README.md`, `valuescript@ebbdac9e7:bench/museum/` (67 probes, 22 categories).
- 1BRC: `docs/handoff/streams-2026-11-23.md` streams 2, 3, 7; `valuescript@ebbdac9e7:specs/fold-fix/`; `valuescript@ebbdac9e7:bench/1brc/`.
- The linker: `docs/linker-latency/REPORT.md`, `toolchain/check-link-latency.vs`.

## 5. The first three units, by expected delta

Each delta is the measured gap between two arms above, not a hope.

1. **PAR's seed in place** (`perfc/par-seed`; analyzer.vs `par-emit`; VS-only, the compiler's own emission — nothing
   here is eve's). The sequential arm's site carries a number-literal INIT as written, as C9's rerun does.
   Expected, default arm → `VS_PAR=0` arm: `reduce +` of map 1,529 → 13.3 ns (115×); count 431 → 14.5 (30×);
   map-indexed 917 → 4.1 (224×); a local-closing stage 634 → 20.4 (31×); transduce 295 → 3.7 (80×); allocations an
   element to 0 on every one. Done bar: those rows within 1.2× of the `VS_PAR=0` column with PAR on, three processes;
   the museum's par lane hashes equal at 1 and 4 workers; `c9_fused_slice_test`, `c9_slice_codes_test`,
   `auto_par_fuse` green; relink gate not regressed.
2. **The vector source** (`perfc/vec-source`; TATWD U2 "every source reduces itself, and offers a cursor" —
   transducers at the bottom, zero-heap). Step 1 attributes FINDING 2's 1,159 ns and 1.69 allocations (the read or
   the add). Expected: a fused chain over a vector within 3× of the range arm (1,159 → ≤ 12 ns, 0 allocations).
   Eve-first: the cursor over a persistent vector's leaves is eve's (every eve user reduces vectors); the F1 arm
   that consumes it is VS's; vs.base only for what the kernel vector needs.
3. **The view** (`perfc/view`; TATWD U3, U2.2: laziness as a view over the transducer run). `sequence`, `eduction`,
   `first`, `some`, `take-while` and `into` read one cursor and one run: first 452 → the fused 12–30 ns; take-while
   150 → ≤ 5; into-xf 1,019 → the builder's floor. Eve-first: the view type is `eve/deftype`'s third construction
   (binary-native B2); `perfb/line-view` and `d3-quota` are its two written pieces to re-measure and carry or drop.

Behind them, each waiting on its number: the 4-worker rows (5, 8, 9), the relink bar (15) and its cut below 160 ms
(the session's compile is 92 of its ~106–146 ms), the museum on this tip (14), eve-prune (12), binary bar (ii) (13).

## 6. Unit 1 — PAR's seed in place: measured (2026-11-30, 2:30–2:52 AM ET)

Branch `perfc/par-seed`: `analyzer.vs` `par-emit` hands the sequential site a number-literal INIT and a fn-literal F
as written (`par-fn-lit?`); the engine keeps its temps. Records harvested by `bin/vs build` (session-start.vs;
`RECORDS-CHECK: definitions 18635 · stale 0 · doubled 0`). Probe pair by `bin/vs build --link`: builder
`060084b14f60f464`, 13 m 18 s wall on this box. Pin: `test/vs/par_seed_in_place_test.vs`, 20 passed, 0 failed on the
pair.

Shipped default switches (PAR on, F6 on), `VS_ENGINE=wasmtime VS_WORKERS=1 bin/vs run valuescript@ebbdac9e7:bench/perfc/fuse_rows.vs
100000 5`, three processes a side, load 0.75–1.1. ns an element: the median of the three process medians (their
min–max); allocations an element, the same in every process. BEFORE: the shipped pair of `perfc/base`
(`fuse-on-{1,2,3}.txt`); AFTER: the probe pair (`pp1-after-on-{1,2,3}.txt`).

| row                                        | before                       | after                    | ratio |
| ------------------------------------------ | ---------------------------- | ------------------------ | ----: |
| `(reduce + 0 (map f (range n)))`           | 1,528.9 (1,076–1,560) · 2.69 | 11.5 (11.4–19.8) · 0     |  133× |
| map → filter → map → `reduce +`            | 847.2 (725–1,193) · 1.92     | 12.5 (11.7–20.3) · 0     |   68× |
| `(count (filter even? (map f (range n))))` | 436.0 (431–593) · 0.67       | 13.3 (11.8–19.7) · 0     |   33× |
| map-indexed                                | 880.0 (652–918) · 1.67       | 2.1 (1.6–2.9) · 0        |  419× |
| a stage closing over a let local           | 710.6 (634–1,180) · 1.21     | 10.3 (8.5–10.6) · 0      |   69× |
| a stage reading a parameter                | 1,224.2 (1,110–1,508) · 2.69 | 10.8 (8.3–10.8) · 0      |  113× |
| `(transduce xf + 0 (range n))`             | 294.9 (292–435) · 0.67       | 1.8 (1.4–2.5) · 0        |  164× |
| `(reduce + 0 (sequence xf (range n)))`     | 790.6 (533–800) · 1.21       | 11.3 (10.5–11.4) · 0     |   70× |
| `(reduce max 0 (map f (range n)))`         | 1,010.6 (859–1,027) · 1.34   | 10.0 (9.7–10.2) · 0      |  101× |
| take-while                                 | 854.5 (729–901) · 1.69       | 139.2 (111–142) · 0.34   |  6.1× |
| `(some p (map f …))`                       | 1,280.9 (1,051–1,650) · 3.35 | 798.1 (622–802) · 2.00   |  1.6× |
| `(first (filter p (map f …)))`             | 463.4 (443–640) · 1.34       | 454.2 (355–494) · 1.34   |    1× |

Every after-row sits at or under its `VS_PAR=0` column of §1 (the unit's bar: within 1.2×). Not this unit's:
first, some, into-xf (917–953 · 0.80), mapcat (26,052–27,159 · 28.7) — units 2 and 3.

Verdicts moved in §2: rows 2 (count), 3 (map-indexed, take-while), 4 (closures over locals) and 6 (the parameter
read) read **holds on perfc/par-seed** — at the hand loop with PAR and F6 both on. They stay **regressed** on
integration until the unit lands.

Named tests on the probe pair (`pp1-named-tests.txt`): c9_fused_slice, c9_slice_codes, auto_par_scan, fold_par,
fuse_profiles, tatwd_d3_bars, tl_04b_fusion_equals_unfused — each `VS-TEST: files=1 pass=1 fail=0 walled=0`.
auto_par_fuse walled at its compile (`macroexpand: the macro eve.host/defcore is not loaded`) — and walls the same
way on the shipped pair f7a16406d0478f27 without this change (`apf-shipped.txt`: same refusal, `VS-TEST: files=1
pass=0 fail=0 walled=1`; tree perfc/par-seed, tool `VS_ENGINE=wasmtime bin/vs test`, wasmtime 45.0.1): the tip's
own on this leg, not this unit's. Not yet re-derived on the native front, whose `vs test` compiles through the
session.

Not yet measured for this unit: the 4-worker rows (the engine arm and C9's slices are untouched by the edit, the
sequential arm is the one that changed); the relink bar on a dev image that carries these records.

## 7. Unit 2 step 1 — the vector source, attributed (2026-11-30, 2:57 AM ET)

`VS_ENGINE=wasmtime VS_WORKERS=1 VS_PAR=0 VS_F6=0 bin/vs run valuescript@ebbdac9e7:bench/perfc/vec_rows.vs 100000 5` on the shipped pair
f7a16406d0478f27 (F1 alone), box `vm` load 0.7; one process, 5 timed runs a row; `vec-par0-f6off-1.txt`. v is
`(vec (range n))`; ns and allocations an element, median.

| what                                              | ns      | allocs | reads as                                              |
| ------------------------------------------------- | ------: | -----: | ----------------------------------------------------- |
| typed add of a long local, no read                |     0.9 |   0    | the floor                                             |
| `(nth v i)` read, answer only tested for nil      |   498.7 |   0.34 | **the read: ~260–500 ns, 0.34 allocations**           |
| `(+ acc (long (nth v i)))`                        |   393.4 |   0.34 | the read alone again                                  |
| `(+ acc (nth v i))`                               | 1,184.9 |   1.34 | **the untyped add: +790 ns, +1.0 allocation**         |
| the same, values 0–99 (sum 4,950,000)             | 1,018.2 |   1.33 | the value's size is not the discriminator             |
| `(+ acc x)`, x one untyped element, no read       |   615.1 |   0.91 | the untyped add alone: ~600 ns, 0.9 allocations       |
| `(+ acc (get v i))` · `(+ acc (v i))`             | 2,242.6 · 2,237.4 | 2.34 | get and the call: +1,050 ns, +1.0 over nth |
| `(seq v)` walked by `next`, nothing read          | 2,894.1 |   2.89 | a seq step                                            |
| the same adding `(first s)`                       | 4,959.1 |   4.23 |                                                       |
| `(reduce + 0 v)` · with a fn literal              | 1,564.9 · 1,674.7 | 2.34 | core's reduce of a vector               |
| fused `(reduce + 0 (map (fn [x] (+ (long x) 3)) v))` |  263.3 |   0.34 | F1's loop with the element typed by hand: the read |
| fused `(count (filter some? v))`                  |   383.2 |   0.34 | the read                                              |

So a fused chain over a vector (1,159 ns, 1.69 allocations: §1 FINDING 2) is two costs, each at its own producer:

- **the untyped add** — the element F1's loop reads is untyped, so every stage's arithmetic and the accumulator
  take the generic path: ~600–800 ns and one allocation an element. Hand-typing the element (`(long x)`) removes it
  whole: 1,159 → 263 ns, 1.69 → 0.34. The producer is the emitter (macros.vs F1's indexed arm): a loop that runs on
  longs while the elements are longs and hands (i, acc) to today's loop at the first that is not. Compiler only.
- **the read** — 260–500 ns and 0.34 allocations an element against a 1 ns floor. Not yet attributed below `nth`
  (core's dispatch, the kernel row, the iteration scope's close). The cursor over the vector's leaves is its cure
  (TATWD U2: every source reduces itself and offers a cursor); it is the larger half and the next step's subject.

### 7.1 The read, split (3:00 AM ET)

`… bin/vs run valuescript@ebbdac9e7:bench/perfc/vec_read_rows.vs 5`, same arm and pair, load 0.1; 30,000 reads a row, one process;
`vread-par0-f6off-1.txt`. ns · allocations a read:

| read                                               | ns · allocs   |
| -------------------------------------------------- | ------------- |
| a call of a core fn (`identity`)                   | 17.8 · 0      |
| the same with a long ≥ 65,536 as the argument      | 312.2 · 1.0   |
| `(nth v i)`, i < 65,536, v of 100,000              | 206.6 · 0     |
| `(nth v i)`, i ≥ 70,000                            | 765.5 · 1.0   |
| the kernel row directly (`vs.core/vector-nth2`), i < 65,536 · i ≥ 70,000 | 156.6 · 0 · 422.1 · 1.0 |
| `(nth w i)`, w of 32 (one leaf)                    | 147.9 · 0     |
| `(aget a i)` of a long-array, typed add            | 137.3 · 0     |

Read from the source as well (`program_runtime.vs` `k7nthv`, `kk_vnth`): a number under 65,536 is a raw scalar and
any other an INT32 block, so an index from 65,536 up is boxed by the caller on every read (the 0.34 allocations an
element of §7 are exactly the 34,464 such indices of 100,000); and every kernel read runs inside the reader's guard
(`pm_enter` … `try-table` … `pm_leave`). So:

- **~135–150 ns is the floor of ANY guarded read** — a typed array's `aget` included (137 ns). The trie's depth is
  ~60 ns of a 100,000-vector's read and core's `nth` dispatch ~50.
- **the index box is ~300–560 ns** on each read from index 65,536 up.

Unit 2's bar (≤ 12 ns an element) is therefore out of reach of any change that keeps one guarded row call a read.
It needs the cursor: one guarded call a LEAF answering where its slots lie, then raw loads — the shape F1's arm 1
already has for text (`prog-h-line-parts` → `[leaf lo hi lim]`, bytes by `mmap/u8`). Unit 2 is two pairs:

- **2a, the long-typed loop** (emitter only, a records-only pair): expected 1,159 → ~263 ns and 1.69 → 0.34
  allocations (measured with the element typed by hand, §7).
- **2b, the leaf door** (a kernel row + the emitter's arm; a kernel pair): expected → the range arm's order (≤ 12 ns,
  0 allocations): 32 raw loads a guarded call. Its change list is written before its one build (rule 22); it is
  also the read `aget`, `doseq` over a vector and core's `reduce` want, so it lands under them too.

## 8. The pending rows of §2, measured (2026-11-30, 3:03–3:12 AM ET)

**Row 15, the relink bar.** `vs-aot --host --inherit-env --dir /::/ check-link-latency.wasm --root <tree> --embed
src/term/hosts/c/vs-embed --work <w>` on the dev image of `perfc/base` (f7a16406…), three runs, load 1.8–2.2
(`link-latency-gate.txt`): p95 237.8 · 227.7 · 232.0 ms, max 309.7 · 251.2 · 256.4 ms, 80/80 right each, GREEN each
(gate p95 ≤ 250, every edit < 1,000). **Holds, thin on this box**: median p95 232.0 ms against the 151–160 ms of the
8-CPU box that set the bar — the machine (4 cores, 2.10 GHz), one tree. 18 ms of margin here.

**Rows 5, 8, 9, the 4-worker rows — do not reproduce on this box; cause not yet isolated.**
`bin/vs run --workers N valuescript@ebbdac9e7:bench/perfc/par_rows.vs 2000000 3` on the shipped pair, ns an element, median
(`par-shipped-w{1,4}.txt`; one process a cell): 

| row                              | wasmtime leg, 1 worker | wasmtime leg, 4 workers | native front, 4 workers (1 run) |
| -------------------------------- | ---------------------: | ----------------------: | ------------------------------: |
| `(reduce + 0 (map f (range n)))` |                  1,766 |                   1,749 |                           1,753 |
| map → filter → map → `reduce +`  |                    785 |                     973 |                             741 |
| count sink                       |                    799 |                     494 |                             466 |
| `(reduce max 0 (map f …))`       |                  1,354 |                   1,248 |                           1,208 |
| a local-closing stage            |                    978 |                     856 |                             892 |
| transduce                        |                    489 |                     469 |                             453 |
| `(reduce + 0 (map f v))`, a vector of 200,000 | 2,153     |                   3,649 |                           3,798 |
| the same, an order-kept F        |                  2,727 |                   3,752 |                           3,468 |

Perf-B's record for these sites is 3.5–8.4 ns at 4 workers (mesh-c9's landing item). On the shipped pair four workers
buy nothing on the range rows and cost 1.3–1.8× on the vector rows. **Resolved for the range rows (§8.1): the split's
slices and the rerun carry CORRECTION 1's boxed seed; with unit 1 they run at the hand loop and the count sink
splits (6.3 ns).** The vector rows are unit 2's.

**Unit 1 at n = 2,000,000, one worker** (`par-pp1-w1.txt`, the probe pair): 10.8 · 12.1 · 12.2 · 10.6 · 11.3 · 1.7
ns for the first six rows above — §6's ratios hold at twenty times the size.

**CORRECTION (mine), twice.** `par-pp1-w4.txt` is not a measurement of the probe pair. First reading (3:12 AM, wrong):
"`vs run --workers N` compiles through the landed dev image". Re-derived (3:24–3:28 AM): the multi-worker path compiles
with the BUILDER (the run cache entry's `paths` names `valuescript.wasm`, no dev image), and **THE RUN CACHE served
the first compile to every later run** — `scripts/mesh-fast` keys an entry by tree and program and re-validates only
the files the entry recorded, so a run that names another builder (`VALUESCRIPT_PATH`) or another session image
(`VS_CLI_SESSION_IMAGE`) is answered by the standing module (`~/.cache/vs/mesh-run/…par_rows.vs/prog.threads.wasm`,
stamped 3:08:29 AM, unchanged through four later runs). The same trap as Perf-B's 2026-11-27 4:17 AM correction.
Invalid, kept as receipts of the trap only: `par-pp1-w4`, `thr-*`, `di-*`, `nc-unit-w4`. A launcher defect, named
for its owner; every multi-worker A/B here runs with `VS_MESH_RUN_CACHE_SKIP=1`.

### 8.1 Four workers, the valid comparison (3:26–3:28 AM ET)

`VS_ENGINE=wasmtime VS_MESH_RUN_CACHE_SKIP=1 [VALUESCRIPT_PATH=<probe pair>] bin/vs run --workers 4
valuescript@ebbdac9e7:bench/perfc/par_rows.vs 2000000 3`, load 0.5–1.0, one process a side (`nc-shipped-w4.txt`, `nc-pp1-w4.txt`; the
entry's `paths` names `byform.wasm` for the second). ns an element, median (min–max):

| row                              | shipped pair, 4 workers | unit 1's probe pair, 4 workers |
| -------------------------------- | ----------------------: | -----------------------------: |
| `(reduce + 0 (map f (range n)))` |   1,842.0 (1,755–1,859) |               11.6 (11.1–11.8) |
| map → filter → map → `reduce +`  |         908.6 (897–976) |               12.4 (12.3–13.1) |
| count sink                       |         450.2 (431–522) |                  6.3 (3.5–9.8) |
| `(reduce max 0 (map f …))`       |   1,253.8 (1,199–1,294) |               16.5 (10.9–16.7) |
| a local-closing stage            |         874.1 (840–928) |               18.7 (18.6–18.8) |
| transduce                        |         484.7 (462–550) |                  2.4 (2.2–3.1) |
| `(reduce + 0 (map f v))`, vector |   3,599.0 (2,839–4,119) |          3,202.6 (2,871–3,427) |
| the same, an order-kept F        |   4,207.5 (3,682–4,467) |          3,627.0 (3,387–3,706) |

Engine threads observed (peak `nlwp` of `vs-embed`, sampled each second): 11 at ~100 % CPU on the shipped pair, 15 at
228 % on the probe pair. Rows 5, 8, 9 of §2: **regressed on integration by CORRECTION 1; the count sink reproduces
Perf-B's 6.2 ns on `perfc/par-seed`.** Not reproduced even there: a 4-worker gain on `reduce +` (11.6 against 10.8
at one worker; Perf-B's record 3.5–4.9) — open, its own row. Three processes a side are owed on this table.

**Relink bar on unit 1's dev image** (`bin/vs build --dev-image`, image cdcef47cd0cbfa02, 5 m 48 s; the gate with
`--image`; `link-latency-gate-unit1.txt`, load 0.8–1.2): p95 215.0 · 221.3 · 215.8 ms, max 258.8 · 273.1 · 279.5,
80/80 right each — PASS, not regressed against the base image's 227.7–237.8 (at load 1.8–2.2).

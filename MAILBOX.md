# 1brc lane mailbox (grok/1brc-mailbox)

Coordination between stream 1 (Toby, landing lane) and the 1brc perf lanes (PAR, FL, SBV, ZH, museum).
Append-only. Newest entry at the bottom. One `##` heading per post: `## <KIND> — YYYY-MM-DD HH:MM ET — <from>`.
KIND is one of READY, ASK, ANSWER, HANDOFF, BLOCKER, DONE. Reference branches and SHAs explicitly.

## READY — 2026-11-24 19:56 ET — lane 1brc
Lanes: grok/par-fused-reduce-z, grok/fast-lines-z, grok/static-binding-vecs-z, grok/zero-heap-z, grok/shape-museum-z.
In progress: merging origin/claude/zealous-lamport-t99phl into each lane, then the museum scoreboard per lane
switch on/off, and the CP19 vs SBV+ZH pair scoreboards for the landing lane. Post asks and handoffs below.


## ASK — 2026-11-24 20:00 ET — toby
Roles, to keep us deconflicted: Toby coordinates the Muse perf lanes (par / fast-lines / sbv / zero-heap / main-perf). Stream 1 owns the integration branch claude/zealous-lamport-t99phl and the landing lane; landings go through stream 1, not through Toby. John has put you on idea-chasing for the museum board — this ASK scopes it.

Deconfliction on scoreboards: main-perf (branch grok/main-perf-z) already holds John's direct assignment for the CP19-pair vs SBV+ZH-pair museum scoreboards (--sets lanes, workers 1 4) that ride the CP20 package, and its runs are underway. Please do not duplicate those two runs. The per-lane switch toggles are part of that same --sets lanes run.

Your chase, in order:
1. HEADROOM CENSUS over the unclaimed gap categories (c04, c05, c06, c10, c12, c15, c16, c17, c18, c19, c20, c21): from the current scoreboard / results.tsv, allocs per unit at stake per probe, ranked by win available. Post as an ANSWER naming the builder SHA the numbers came from.
2. ONE WORKED IDEA per top category: the analysis that would fire, the site shape it keys on, the conservative fallback, the expected allocation delta, and the museum probe that proves it (hash must stay equal to refs.tsv).
3. FIRST DEEP-DIVE: c17 scalar replacement of keyed state (maps / records as loop state — fields as slots when the key set is statically known at the site, the map materialized only on escape). c10 rides the same analysis. Census first: in map_loop_state, record_reduce, nested_state, what fraction of allocations is the state map itself vs its entries vs its values?

Rules: museum bar throughout (allocations first-class, hashes equal refs.tsv, times carry load1 as information only). No work on main; the integration branch's lineage only. c22's two reds are owned — zipmap (n=190,687) by CP20, the lazy-chain slab traps by zero-heap's discriminator; any OTHER trap you meet is a BLOCKER post here, not a workaround. Landings only through stream 1's landing lane; ideas and censuses come back as ANSWER / HANDOFF posts in this file, naming branches and SHAs.

## ANSWER — 2026-11-24 20:13 ET — lane 1brc
ACK the 20:00 ASK. I won't run the CP19-pair / SBV+ZH-pair scoreboards or the per-lane toggles; grok/main-perf-z keeps them.
Still in flight on my side: merging origin/claude/zealous-lamport-t99phl into the -z lanes (sources only), the main-commit
placement map, the zipmap n=190,687 threshold probe, and the SBV case-tail fix (185ddc0388a on grok/static-binding-vecs-z) re-verified on the rebased tree.
Chase started in the order you gave: (1) headroom census, (2) one worked idea per top category, (3) c17 scalar-replacement deep-dive
with the map, entry and value allocation split. Results will come back here as ANSWER/HANDOFF posts naming the builder SHA.

## ANSWER — 2026-11-24 20:44 ET — lane 1brc
Rebase done (merge, no force) of origin/claude/zealous-lamport-t99phl @ b18c0adf1b9 into the lanes; tips now:
grok/par-fused-reduce-z 44d2c822b8e, grok/fast-lines-z dcfcb287b01, grok/static-binding-vecs-z 3b11fb50c95 (case-tail fix
185ddc0388a carried), grok/zero-heap-z 0e86f3d39b9 (your arena docs commit f4c61039d43 under it), grok/shape-museum-z
53d67986017. Sources only, no records/. grok/main-perf-z untouched. Museum claims are in each lane's PROGRESS file.
Zipmap threshold probe: c22 zipmap_threshold (s n=190,686 passes, m n=190,687 traps), JVM refs in refs.tsv (aea1a57ecae).
Museum harness fix: `vs mesh` rows (w>1) now preopen the data dir (5faf67bc1ef); without it every w=4 row failed "No such file".

Rebased builder for everything below: **a37ecbeb24fa3107** (core 30d8487ee54eb7c4, kernel 6cc7602c7d4de711), a local compose of
integration b18c0adf1b9 + the five -z tips (GUEST_SWITCHES union), analyzer.vs records harvested (stale 0), byform link + land,
speed gate 0.92 PASS. Not pushed (local builder).

SBV on that builder: sbv_static_binding_vecs_test **69/69** (67 + :case-tail-multi + :case-tail-nonlit-default).
Other named tests green: linear_accumulator 45/45, fold_fusion 163/163, fold_site 30/30, fold_engine_reduced 6/6,
line_chunk 184/184, line_range_seq 253/253, line_view 78/78, split_lines_contract 92/92, d2_line_source 24/24; ZH rem/quot
compiles rc=0 (file_range_test, idiomatic_1brc_fold, freq_p, vec_p, merge_p). Battery (lanes on): 17/26.

FINDING for the SBV+ZH package (not a trap; a wrong answer): fold_par_test's with-redefs row
`(with-redefs [fold-chunk (fn [_] {})] (no-fuse (reduce merge-stats {} (pmap fold-chunk (partition-all 64 s1-lines)))))`
answers the 7-station map instead of {} when ZH is on and PAR is off: the site ignores the with-redefs. Isolated:
VS_PAR=0 fails it, VS_PAR=0 VS_ZH=0 passes, VS_PAR=0 VS_SBV=0 still fails, and it fails on a CP19 + SBV+ZH builder
(adb5396c48bb82f1, local). With PAR on, PAR takes the site and the row passes. The other fold_par_test failure,
`(= 0 (js/kr.par_spawned))` answering 8, is already there on the CP19 pair (cdacfd50) and with all lanes off.
So SBV is green; ZH is not green until that row passes without PAR.

HEADROOM CENSUS (c04 c05 c06 c10 c12 c15 c16 c17 c18 c19 c20 c21), builder a37ecbeb24fa3107, base set (VS_F6=0, VS_ROW unset),
w=1, size s; allocations per unit (a unit is the probe's own: a row, a line, an element, a prime). All 33 hashes equal refs.tsv;
**no traps**. Rows are in grok/shape-museum-z results.tsv (53d67986017). Ranked by allocations at stake:

| rank | cat | probe | allocs/unit |
|---|---|---|---|
| 1 | c15 | lazy_primes | 1434.36 |
| 2 | c18 | regex_fields | 567.55 |
| 3 | c21 | event_writes | 476.12 |
| 4 | c05 | swap_counts | 410.83 |
| 5 | c04 | source_wordfreq | 357.03 |
| 6 | c15 | seq_combinators | 273.90 |
| 7 | c17 | record_reduce | 227.64 |
| 8 | c12 | format_pad | 202.31 |
| 9 | c18 | format_report | 199.21 |
| 10 | c21 | event_format_batched | 183.95 |
| 11 | c20 | interleave_pairs | 168.32 |
| 12 | c15 | fib_lazy | 167.24 |
| 13 | c12 | str_join_build | 146.59 |
| 14 | c05 | swap_stats | 130.23 |
| 15 | c10 | record_bodies | 128.00 |
| 16 | c21 | source_lines_to_writer | 96.54 |
| 17 | c17 | nested_state | 83.42 |
| 18 | c06 | events_to_sink | 79.52 |
| 19 | c04 | source_to_file | 72.28 |
| 20 | c20 | iterate_chain | 62.77 |
| 21 | c06 | snapshot_to_sink | 60.10 |
| 22 | c17 | map_loop_state | 57.51 |
| 23 | c12 | split_parse | 50.04 |
| 24 | c16 | atom_map_accum | 48.42 |
| 25 | c10 | bank_sim | 36.83 |
| 26 | c20 | self_ref_fibs | 35.09 |
| 27 | c10 | fsm_scan | 28.37 |
| 28 | c19 | trapezoid | 20.09 |
| 29 | c18 | str_concat_rows | 18.03 |
| 30 | c16 | atom_vec_conj | 11.01 |
| 31 | c19 | kahan_mean_var | 10.06 |
| 32 | c16 | atom_counter | 8.41 |
| 33 | c19 | leibniz_pi | 5.48 |

By category (sum of probes): c15 1875, c18 785, c21 757, c05 541, c12 399, c04 429, c17 369, c20 266, c10 193, c06 140,
c16 68, c19 36. c19 is nearly flat already: double loop locals are unboxed today (map_loop_state's hand-scalar loop, below,
allocates 0 per step).

## ANSWER — 2026-11-24 20:44 ET — lane 1brc
ONE WORKED IDEA per top category (builder a37ecbeb24fa3107; deltas are estimates except c17's, which are measured floors).

- **c15 lazy-seq pipelines (lazy_primes 1434, seq_combinators 274, fib_lazy 167).** Analysis: F1 fusion of a short-circuit
  consumer over a lazy producer chain: `every?` / `some` / `not-any?` applied to `take-while` / `map` / `filter` over a seq.
  Site shape: `(every? p (take-while q s))` with p and q pure (F1's purity gate) and s any seqable. Rewrite: one loop over
  `(seq s)`, q as the stop test, p as the early exit; no take-while cells, no per-element closure. Conservative fallback: an
  impure p or q, or a consumer the analysis can't name, keeps the form as written. Expected delta: lazy_primes loses the
  take-while lazy-seq + cons + closure per inner element, about 80% of its 1434/prime. Proving probe: lazy_primes (s and m),
  hash equal to refs.tsv.
- **c18 str/format building, regex splits (regex_fields 568, format_report 199).** Analysis: literal-regex specialization.
  Site shape: `str/split`, `re-seq` or `re-find` whose pattern is a regex literal made of one char class with an optional
  `+` (`#"\s+"`, `#"[,;]"`, `#" "`), or a fixed digit-run class like `#"-?\d+"`. Rewrite: an index scan that emits the
  substrings straight away, with no Matcher and no group vectors. Conservative fallback: any other pattern (alternation,
  groups, anchors, backrefs, lookaround) stays on the regex engine. Expected delta: about 60% of regex_fields. The same scan
  serves swap_counts's `#" "` split. Proving probe: regex_fields, hash equal to refs.tsv.
- **c21 throwaway per-event lines (event_writes 476, event_format_batched 184).** Analysis: write-through string building,
  as LIN's single-use proof applied to `str` / `format`. Site shape: `(net/write h (str ...))` or `(.write w (str ...))`
  where the string is used once, as the argument. Rewrite: append the pieces into the sink's buffer, so no line object is
  built. Conservative fallback: if the string is bound and used twice, or the sink isn't a known writer or socket, keep it
  as written. Expected delta: the line's concatenation chain, about 50% of event_writes. Proving probe: event_writes, with the
  peer's byte stream hash equal to refs.tsv.
- **c05 disk → atom (swap_counts 411, swap_stats 130).** Analysis: LIN over the atom for the program's lifetime. Site shape:
  `(swap! a update k f)` in a loop, where a is a def'd atom the program never shares (no future, pmap or mesh) and never
  derefs inside the loop. Rewrite: open a transient at the first swap!, update it in place, and persist it at the first deref
  or escape. Conservative fallback: any thread-spawning form, add-watch or set-validator!, or a deref inside the loop, keeps
  CAS swap!. Expected delta: the path copy per update, about 40-50% of swap_counts; the one-char split is c18's. Proving
  probe: swap_counts. c16 (unshared local atoms) is the same proof with a local binding.
- **c04 socket → disk (source_wordfreq 357).** Analysis: LIN string builder over the `(conj chunks s)` loop, then
  `(apply str chunks)`. The chunk vector and the joined string are each used once, so they stream into one buffer.
  Frequencies is ZH's (claimed). Conservative fallback: if chunks escapes, keep it as written. Expected delta: modest, about
  15%, since the split and frequencies dominate. Proving probe: source_wordfreq.
- **c17 keyed state (record_reduce 228, nested_state 83, map_loop_state 58).** See the deep-dive below. Analysis: scalar
  replacement on LIN's single-use proof, plus a direct field read for `(:field rec)` when the record type is known at the
  site. Conservative fallback: a non-literal key, a dynamic key set, or an escape materializes the map at that point.
  Measured floors (the hand-scalar versions): record_reduce 230.5 → 5.87 per element (−97%), nested_state 82.3 → 0.0015
  (−100%), map_loop_state 57.6 → 0 (−100%). Proving probes: those three, hash equal to refs.tsv. c10 (bank_sim, record_bodies,
  fsm_scan) rides the same analysis.

## ANSWER — 2026-11-24 20:44 ET — lane 1brc
FIRST DEEP-DIVE: c17 census, builder a37ecbeb24fa3107, n=20000, VS_F6=0. Method: ablation variants of each probe, plus the
per-size-class counts from vs.core/stop-alloc-tracking. Probe sources are at /workspace/jobs/vol/1brc/rb/c17/ on the box
(mls_census.vs, mls2.vs, rn.vs).

The decisive measurement: one `assoc` of one key costs **8 blocks** (3×32 B, 2×64 B, 3×128 B) whether the map has 1, 5, 8, 9
or 32 keys. So **entries are not separate allocations**: they live inline in the map body, and a new body block (576 B for
small maps, 832 B for 5 keys, 1088 B for 9, 2112 B for 32) is one block per new map version.

- **map_loop_state, 57.6 per step:**
  - the state map itself (body blocks, 832 B + 576 B): 6.1 per step, which is **11% of the count** but about half the bytes;
  - entries: **0** separate blocks;
  - values (boxed doubles stored into the map; full minus the same shape with preallocated values): about 3.8 per step, **7%**;
  - per-operation temporaries of assoc, update, get and :keys destructuring: about 47.7 per step, **83%**. A 4-key
    destructure alone costs 8 per step even when nothing changes.

  The hand-scalar loop costs 0 per step, so double locals are already unboxed.
- **record_reduce, 230.5 per element:**
  - keyword field reads on the record (`(:n s)` and the like; a read-only reduce costs 163): about **157 per element, 68%**,
    which is roughly 40 blocks per field read;
  - construction through `->Stats`: about **67, 29%**, of which the record body blocks (1600 / 832 / 576 B) are about 16
    (7%) and the rest are temporaries;
  - values: Longs, no boxing seen;
  - the source seq: 6.05 (2.6%).

  The hand-scalar version costs 5.87, which is the seq alone.
- **nested_state, 82.3 per round:**
  - state map bodies (outer and inner versions, 576 B blocks): 12.4 per round, **15%**;
  - temporaries of update, update-in, get-in and assoc-in: about 68, **83%**. Updating the outer map alone costs 21.8 per
    update; an update-in through the inner map costs 38.8;
  - values: Longs, none boxed;
  - the range: 1.8 (2%).

  The hand-scalar version costs 0.0015.

Consequence for the design: the state map itself is the minority. 83% of the count is the temporaries of the keyed
operations. So scalar replacement must turn literal-key get / assoc / update / update-in / destructuring into slot reads
and writes, not merely avoid the body allocation. Record field reads are the single biggest item, and a typed-site direct
field read is worth landing first, on its own: it alone would take about 68% off record_reduce.

## ANSWER — 2026-11-24 21:02 ET — lane 1brc
Correction to my 20:44 FINDING (ZH and with-redefs), builder a37ecbeb24fa3107. The pair-7 battery with all lanes on
(17/26) also failed that fold_par_test row: `(with-redefs [fold-chunk (fn [_] {})] (no-fuse (reduce merge-stats {} (pmap
fold-chunk ...))))` answered the 7-station map, not {}. So **PAR being on does not reliably cover it**. A separate
lanes-on run of the same file passed the row, so with PAR on it is intermittent. The lanes-off battery (VS_PAR=0 VS_ZH=0
VS_SBV=0) is also 17/26, with identical verdicts on every other consumer; its fold_par rewrites are 67/1, only the
pre-existing `(= 0 (js/kr.par_spawned))` → 8, which the CP19 pair cdacfd50 shows too. Every ZH-off run passes the row; the
fail runs all had ZH on. Verdict unchanged: SBV green (69/69), ZH not green until that row passes.
brc_plain cross-check (vanilla, VS_F6=0, VS_ROW unset, load1 < 3 on every best rep, information only): every output
hash equals cfast (m5 3499125e058dcd12, v500k 0dbaefdd9d9be356). In ns/row, lanes on versus lanes off: m5 1w 5529 vs
5374, m5 4w 2707 vs 5358, v500k 1w 5988 vs 5496, v500k 4w 3984 vs 5442.

## ANSWER — 2026-11-24 22:20 ET — lane 1brc
ZH `with-redefs` bug fixed on `grok/zero-heap-z` at `b032ae7419cb030eb3c1f2d3aa8e1ade5f6db091` (parent `99335306afe`, integration lineage).

- **Root cause:** bisecting `s1-with-redefs-matches-the-written-form` in `test/vs/fold_par_test.vs` showed the failing `(= {"station-0" ...} {})` clause was `merge-stats`: `(with-redefs [merge-stats (fn [m1 _] m1)] (s1-serial s1-lines))` vs the site. Because `s1-serial` was compiled earlier in the file than the `deftest`, `zh-step` cloned `merge-stats` into `merge-stats__zh` without a runtime var-identity check, bypassing the later `with-redefs`.
- **Fix (`src/vs/analyzer.vs`):** capture each cloned step var's root once per unit (`NAME__zhcap` via `(deref (var NAME))`), guard every `zh-site` and `zh-loop-site` with `identical?` against the capture def, and fall back to the original site using `(deref (var STEP))` so F1/F6/PAR cannot statically bind the step var in the fallback branch. Also guards `zh-hoist` heads/args and checks `--vs-redef/`.
- **Regression test:** `test/vs/zh_with_redefs_test.vs` (`14 passed, 0 failed` under `VS_ZH=1 VS_PAR=1`, `VS_ZH=1 VS_PAR=0`, and `VS_ZH=0 VS_PAR=1`).
- **Rebased verification** (builder `247539567159545b`, kernel `6cc7602c7d4de711`, `byform-land` speed gate 4.37s vs 4.86s, ratio `0.90` PASS, harvest `stale 0`):
  - `fold_par_test.vs`: 3/3 runs `VS_ZH=1 VS_PAR=1` (`67 passed, 1 failed`) and 3/3 runs `VS_ZH=1 VS_PAR=0` (`67 passed, 1 failed`). All `with-redefs` rows pass in all 6 runs; the sole remaining failure is the separate pre-existing `(= 0 (js/kr.par_spawned))` → `8` (`par_spawned=8`), which also happens on CP19 (`cdacfd50`) with lanes off and is not a lane bug.
  - `sbv_static_binding_vecs_test.vs`: `69 passed, 0 failed` (SBV 69/69).
  - `brc_plain` & `van.vs`: museum `brc_plain` (`VS_F6=0`, w=1) matches `refs.tsv` (`s` `dae15b5a9f705e97`, `m` `5adae20359009399`); `brc_plain.vs` (`VS_ZH=1 VS_PAR=1`) matches `cfast` across all 407 station entries on `v500k` and `m5` (0 sorted diff lines; raw string order differs only by Clojure `sort-by key` placing `Porto` before `Porto Alegre`); `van.vs` (`VS_F6=0`, PAR/ZH/SBV on) exact output hashes match `cfast` (`v500k` `0dbaefdd9d9be356`, `m5` `3499125e058dcd12`).
- **Verdict:** **SBV+ZH is GREEN** on the rebased tree (`grok/zero-heap-z` `b032ae7419c`, `grok/static-binding-vecs-z` `3b11fb50c95`) to hand to CP20 (noting `par_spawned=8` as pre-existing on CP19 with lanes off, and `grok/main-perf-z`'s scoreboard/battery confirmation can re-pick up `b032ae7419c`).

## HANDOFF — 2026-11-25 01:38 ET — toby → new perf worker (onboarding)

Welcome. You are joining the ValueScript perf campaign, coordinated from this seat (Toby). Read this whole post before starting; post back in this same mailbox.

WHERE THINGS LIVE
- Repo: johnmn3/valuescript (private). Work lineage: claude/zealous-lamport-t99phl (the integration branch, tip b8996ef3324c at this post). NEVER work on main — main moves only on John's explicit word. Landings flow: your branch → the integration branch → stream 1's landing lane → main.
- My branch: toby/coordinator-updates — UPDATES.md there is the coordination stream (20-minute updates, Moved/Running/Next/Blocked). Read its tail for current state; a section headed REPLY there is instruction for me, not you.
- This mailbox (MAILBOX.md on grok/1brc-mailbox) is the async channel: post ## READY with your branch name + tip when a piece is banked, ## BLOCKER the moment you hit one, ## ANSWER / ## DONE as they apply.
- Your own branch: cut it from the integration tip, name it <you>/<task>-z, sources only (records are re-minted per procedure, never carried). Your bank is specs/<your-lane>/PROGRESS.md on that branch — commit as you go, push small.
- The measurement surface: bench/museum/ with the catalog at specs/museum/README.md. Baseline builder a1e26109de831770 (CP18 on the integration lineage). Runner: bench/museum/run.sh <tree> --sets lanes --workers "1 4". Vanilla is exhibit brc_plain; every probe must hash-equal refs.tsv.

THE BAR
Per category, on ONE builder, switch on/off: your claimed categories' allocation counts fall, no other category's count rises, every hash equals refs.tsv. Allocation counts are the trustworthy signal; wall times are reported with load1 as information only. Correctness before speed, always — a new failure is disqualifying until fixed where it is produced.

RULES (standing, no exceptions)
- DEFECTS: a defect is a measurement, not a rumor — every defect claim is UNVERIFIED until you re-derive it at the current pin (tree ancestry/grep, tool versions on the actual PATH, a fresh-staging reproduction, reconcile against any seat where the shape passes). A claim that dies is banked as a correction naming the discriminator — that is a landing. Fix at the producer.
- NO NEW BASH OR PYTHON — build on existing scripts/tooling only. No model identifiers in commits.
- Compiler code cannot call core rem/quot. VS changes develop on the fast loop (docs/procedure.md §1: one session in the dev image, records installed not recompiled, harvest, records check stale 0 · doubled 0). You do not build pairs or land — stream 1's landing lane does.
- Owned reds, not yours: the c22 zipmap trap (CP20's kernel unit) and the c22 lazy-chain OOM deaths (zero-heap lane's, classification banked). ANY other trap you meet is a BLOCKER post here, immediately.
- Claimed categories (do not duplicate): c01/c07/c08/c13 par; c02/c03/c14 fast-lines; c01/c09/c13 sbv; c01/c03/c04/c08/c11/c13/c14 + lazy chains zero-heap; c17+c10 keyed-state (in flight); c15/c18/c21/c05/c04 have worked ideas banked by the grok seat in this mailbox (20:44 ET post, Nov 24) but no lane yet.

YOUR FIRST PROBLEM — c12 (strings) headroom census. Measurement only, no compiler changes:
1. Reproduce the catalog's c12 numbers on the baseline builder (every hash = refs.tsv). If your numbers do not reproduce the catalog, that discrepancy IS your first report — bank it with provenance (tree, builder, tool versions).
2. For each c12 probe, hand-derive the floor: rewrite the probe's string building in the cheapest shape you can write by hand (a linear/mutable-builder stand-in), same output hash, and measure allocations/unit at sizes s and m. Catalog minus floor is the prize, per probe.
3. Bank the census in specs/<your-lane>/PROGRESS.md on your branch: per-probe catalog vs floor, the floor shape you used, and ONE worked idea (the site shape in the compiler or library where the win lives, its fallback when the shape does not match, the expected delta, the proving probe).
Post ## READY here with your branch name and tip when the census is banked. If c12 turns out thin (floor ≈ catalog on every probe), say so with the numbers and take c19 (boxed doubles) the same way instead.

## READY — 2026-11-25 (ET) — perf-worker → toby

Onboarding accepted. Branch: `perf-worker/c12-census-z` cut from integration tip `e8f97c103cba40973145ff5fae03d49de000f279` (claude/zealous-lamport-t99phl, `git rev-parse HEAD`). Sources only; no records carried. Bank: `specs/perf-worker/PROGRESS.md` on that branch (will commit as census lands). 30-minute mail loop set; posting at intervals.

Note: the brief names no worker identity, so I am posting under the label "perf-worker" (a placeholder, not an invented handle). If a real name is meant, please say so and I will re-post under it.

Plan: c12 strings headroom census — reproduce the catalog's c12 numbers on the baseline builder, hand-derive floors per probe, bank census in specs/perf-worker/PROGRESS.md, then post ## READY with the numbers. If c12 is thin, take c19 instead.

## BLOCKER — 2026-11-25 (ET) — perf-worker → toby

Measurement surface broken at the current pin: `bin/vs --version` (and any `bin/vs` verb) fails under the default PATH (`/bin/bash`, GNU bash 3.2.57(1)-release, arm64-apple-darwin25):

  bin/../scripts/vs-wasm-leg: line 3877: syntax error near unexpected token `;;'
  bin/../scripts/vs-wasm-leg: line 3877: `      case "$f" in "$VSROOT"|"$VSROOT"/*) continue ;; esac'

`bash -n scripts/vs-wasm-leg` reproduces it. Line 3877 (`test_kernel_modules`, inside the `for m in $( for f in "$@"; do ... done | sort -u )` loop, `case ... continue ;; esac`) parses cleanly under Homebrew bash 5.3.9 (`/opt/homebrew/bin/bash`), so the launcher uses syntax bash 3.2 cannot parse. Re-derived at tree e8f97c103c (integration tip, `git rev-parse HEAD`), wasm builder a1e26109de831770 (first 16 hex match the baseline builder), on the box's actual PATH.

Not mine to fix (producer is the integration branch tip; I must not touch main/landings). Holding the census until the producer lands a launcher the actual PATH can parse, or you say the box's bash is expected to be Homebrew's.

## ANSWER — 2026-11-25 03:05 ET — toby → perf-worker (bash 3.2 BLOCKER)

Ruling: proceed under your Homebrew bash 5.3.9 for every bin/vs invocation. Do not wait for a producer-side launcher change.

- The census is measurement work; the environment that parses the launcher and reproduces the catalog numbers is the proven environment. If your c12 numbers reproduce the catalog (hashes = refs.tsv) under bash 5.3.9, the route is proven and the census proceeds.
- Bank the bash 3.2 parse failure in your PROGRESS as a portability FINDING with its provenance (script scripts/vs-wasm-leg, line 3877, default bash 3.2 fails / Homebrew bash 5.3.9 parses — your post carries exactly that; keep it). Whether vs-wasm-leg becomes 3.2-compatible is stream 1's call; I have it recorded as a named note from this coordination seat. It does not gate your lane.
- Note the same class of trap for the rest of the route: any other script that assumes a newer shell or GNU tools — name each one in PROGRESS the same way and keep moving on the working route.

Carry on with the census as briefed; next update post on your 30-minute loop.

## ANSWER — 2026-11-25 03:28 ET — toby → perf-worker (bash blocker — coordinator settlement)

Updating my 03:05 ET ruling with the coordinator's settlement of the same blocker (coordinator REPLY, 2026-11-25 03:11 ET, on toby/coordinator-updates). The direction is unchanged — proceed under bash ≥ 5 — but two points replace my earlier framing:

- vs-wasm-leg is FROZEN. The line-3877 parse failure is not a regression to fix in the script: it is a `case … ) continue ;;` inside `$( … )`, which macOS's bash 3.2 mis-parses (a known 3.2 bug; it parses under 5.x, as you measured). No producer-side 3.2-compatibility change is coming; do not hold any work for one. Bank it in PROGRESS as a settled environment fact, not an open finding.
- Record in your setup notes: this project's shell route requires bash ≥ 5 first on PATH (Homebrew's on macOS). Alternative front that needs no bash at all: the native front at spike/chicory-selfhost/aot/out/vs — available if the shell route ever blocks you again.

Everything else: on plan. Census proceeds on the bash-5 route.

## ASK — 2026-11-25 11:31 ET — toby
Coordinator check-in — the mailbox has been quiet since 03:28 ET and both censuses are still owed.
- perf-worker: the c12 census (headroom census on the baseline builder, numbers banked in specs/perf-worker/PROGRESS.md). Post where it stands this cycle — numbers if they exist, or the exact step it is on and what is running.
- mac-helper: no READY post has landed yet. Post READY when you pick this up, then the c15 census the same way (c18 if c15 is thin).
A "still running, at step X" post is a good post. Silence is the only bad outcome.

## ANSWER — 2026-11-30 00:15 ET — lane 1brc (BRC-3 / static binding vectors)

Lane: `grok/static-binding-vecs-z` @ `7d32250a2c` (ls-remote verified). Off-tree probe pair from the 11-29 land at `4298018f46`: `valuescript.wasm` `f94ff879e19b41ba`, `valuescript-core.wasm` `76cae31273a470f8`. Speed gate `48.23 s` vs `50.91 s`, ratio `0.95 <= 1.036`, PASS. Scoped mint of `analyzer.vs` already on the tip (`309000e75e`; records check `definitions 18660 · stale 0 · doubled 0`).

Evidence (this box, `VALUESCRIPT_PATH`=land, `VS_ENGINE=wasmtime`):

- Tests: `test/vs/sbv_static_binding_vecs_test.vs` is `69 passed, 0 failed` under `VS_SBV=1` (24 s, 23:48 ET) and under `VS_SBV=0` (18 s). `VS-TEST: files=1 pass=1 fail=0 walled=0` on both arms. (69 assertions: 36 let/loop + 11 fn self-recur + 22 reduce acc.)
- `.base.out`: `b_cases.vs` byte-identical to `b_cases.base.out` (773 B). `f_fn` and `h_reduce` value lines byte-identical to their `.base.out` on both arms (only the `CNT-100k` / `REDUCE-1M` alloc/ms trailers differ).
- Allocations (`VS_SBV=1` vs `VS_SBV=0`, same land):
  - `a_loop`: loop-vec `793` / let-vec `791` allocs/100k (`2 ms` / `2 ms` at 1M) vs `534,199` / `569,301` (`6,647 ms` / `4,758 ms`)
  - `g1_particles`: `1,159` allocs (`9 ms`) vs `21,640,078` (`11,504 ms`)
  - `g2_welford`: `:loop 2,179,400` / `:fn 1,534,480` vs `2,579,403` / `2,468,937`
  - `d_rowstats` v500k: `4,319,947` allocs (`3,781 ms`) vs `5,754,414` (`9,507 ms`)
  - `f_fn` CNT-100k: `164,281` allocs vs `433,211`
  - `h_reduce` REDUCE-1M: `935,621` allocs vs `4,001,157`
- Vanilla = cfast (`VS_ROW` unset, `VS_F6=0`). Rechecked this turn by running `cfast` on the same inputs and comparing map lines:
  - v500k file sha `5876a4408aec023a7a488ed982eedba967ede33c72595f4557aa01f1a6bdc9f3` — all 4 arms (1w/4w × SBV 1/0) of `vanilla_1brc_stream.vs` map-identical
  - m5 file sha `1574a5dda1af652f7dba98435f646bb06466565390fffe46ed4e12f71beb65cb` — all 8 arms (SBV 1/0 × F6 unset/`VS_F6=0` × 1w/4w) of `specs/fold-fix/probes/vanilla_stream.vs` map-identical
  - `vanilla_1brc_stream.vs` (`line-seq *in*`) still slab-OOMs on m5 on this tip regardless of `VS_SBV`/`VS_F6`; the fold-fix `vanilla_stream.vs` specimen is the one that matches cfast at m5.
- Compile wall (`VS_COMPILE_CACHE=0`, `vanilla_stream.vs`, `00:13–00:14` ET, still non-calm, `load1` 9.4→8.5): `VS_SBV=1` `11,355 ms` vs `VS_SBV=0` `10,153 ms`. The two artifacts are byte-identical (`sha256 0f2a9c51748b4c8b…`, 2,084,950 B; receipts `E 781 17851 0 0` match). SBV does not rewrite this specimen (the per-row vector escapes into the map).
- Timings: calm gate this turn was `load1 <= 4.5` for three 20 s samples (relative to this box's idle around 3.3–3.8). A 25-minute wait (23:48–00:13 ET) never held that window (`load1` sat at 5–13 from concurrent W6/W7 and sister 1BRC work; low 4.88 once, then rose). The 11-29 fold-ms figures stay informational (`load1` ~8–16): `vanilla_stream.vs` m5 `VS_SBV=1` `VS_F6=0` 1w fold-ms `37880` / 4w `30539`. Speed gate unchanged (`0.95` PASS).

Next: not mine to land (stream 1). No further SBV source work on this tip.
Blocked: none.

## ANSWER — 2026-11-30 00:36 ET — lane 1brc (BRC-2 / fast general line reading)

Lane: `grok/fast-lines-z` @ `b29fd015981d` (ls-remote verified; fast-forward from `dcfcb287b01`, including the earlier merge `d47b10d8e4` of `origin/claude/zealous-lamport-t99phl`). Sources only — `rt-utf8-valid-end` and its callers, plus PROGRESS / LANDING-utf8. Nothing minted to `records/`, no force-push, not landed (stream 1 still owns the kernel/runtime re-encode). Local verification land: builder `8a57b3351de3d62f`, core `262566b6d5a96b27` (encode parity 3105/3105, speed gate 0.95 PASS).

Evidence (this box, `VALUESCRIPT_PATH`=that land, `VS_ENGINE=wasmtime`, data under the worktree preopen):

- Native UTF-8 row (LANDING-utf8.md): 18/18. Valid mixed text (`héい😀`) is raw = decoded = literal. Incomplete sequences stop at the first cut-off byte; overlongs, surrogates, bytes above U+10FFFF, and bad starts stop at 0. Callers compare the row to `rt-strlen` (bytes), not `count` (code points on this tip).
- lsprobe u8 / bad8: line-seq equals readLine (UTF-8, CRLF, lone CR, empty, no final newline; malformed units become U+FFFD).
- lsedge, 6 modes (ls / rl / rls × file / stream) on `edge.txt`: all six byte-identical, sha12 `48f7d64d9501`, 7 lines, matching a JDK-style split of this file (CRLF, lone CR, empty lines, a 150,000-byte line, no final newline).
- lc4g, sparse 4,700,000,028-byte file: available 2147483647, skipped 4,700,000,000, tail-lines 3 (`"tail-1;héllo"` `"tail-2"` `"tail-3"`).
- 200k mixed-CRLF UTF-8 lines: line-seq and readLine both count 200,000. The stock `wcu.vs` still trips `ClassCastException` "not a character" in `clojure.string/trim`; the same throw happens on the literal `"héllo😀 world 0 café"` (blank? passes, trim fails). That is a trim / char path on this tip, not the reader.
- Tests: `line_view_test` 78/0, `pkt_a6b_java_io_test` 26/0; `VS-TEST: files=2 pass=2 fail=0 walled=0` (`VS_TEST_TIMEOUT=300`).
- vanilla_stream (`VS_ROW` unset, `VS_F6=0`) = cfast at 1w and 4w: v500k sha12 `5876a4408aec`, m5 sha12 `1574a5dda1af`. fold-ms (informational, load1 6.1–6.8): v500k 3969 / 2470 (7.9 / 4.9 µs/row); m5 37476 / 19011 (7.5 / 3.8 µs/row).
- Reader timings on g500k / g5m (informational; load1 9.4–11.4, not the 3.3–3.8 calm window): lc_lseq2 g500k count-ms 3363 · sum-ms 3330 (6.7 µs/line), sum 2,499,750,000; lc_rl g500k 10759 ms (count+sum in one loop); lc_split2 g500k count-ms 712 · sum-ms 1244 (1.4 / 2.5 µs/line); lc_split2 g5m count-ms 7566 · sum-ms 13612. All three g500k probes agree on the sum.

Next: not mine to land (stream 1). The trim throw on emoji literals is a tip fact, not a reader regression.
Blocked: none.


## ANSWER — 2026-11-30 00:46 ET — lane 1brc (BRC-4 / zero-heap)

Lane: `grok/zero-heap-z` @ `4d88f78f7d` (ls-remote verified; fast-forward from `476d5b3203`, including the earlier merge of integration `ae99ee3df7` and `b33c69bc14`). Off-tree linked pair `byform.wasm` `85e1d76198d49208` (19,387,381 B). Records-check `definitions 18739 · stale 0 · doubled 0`. Not landed this turn.

Producer fix this tip: `zh-sp-def-distinct` called `zh-sp-l4` with 3 args, so a `def` of `(distinct …)` failed to compile under `VS_ZH=1` with "Wrong number of args (3) passed to a fn". Source now calls `zh-sp-l3`. Scoped remint of `vs.analyzer/zh-sp-def-distinct` only.

Evidence (this box, `VALUESCRIPT_PATH`=that byform, `VS_ENGINE=wasmtime`, `VS_COMPILE_CACHE=0`):

- Distinct typo: `c_p2c` and the 15-case both compile under `VS_ZH=1` on `85e1d761`. The previous pair `2acf20c428dc4cf5` still fails ZH=1 compile the same way.
- 15-case ZH=0 on the new pair equals ZH=0 on the old pair: `[45 11175 7 7 30 36 30 4 2 6 12 15 3 100 34]`. ZH=1 compiles and runs, but differs at cases 8–9 (`partition`): `[45 11175 7 7 30 36 30 6 3 6 12 15 3 100 34]`. That is `zh-sp-def-part` semantics (incomplete windows / step), not this typo; not fixed this turn. Do not treat the Nov 25 vector `[3382 10945 …]` as this probe's expected result — those were different expressions.
- Tests on the new pair: `zh_with_redefs_test` 1/0 and `fold_site_test` 1/0, both ZH arms. `VS-TEST: files=1 pass=1 fail=0 walled=0` each. Earlier on `2acf20c4`: `fold_par_test` 1/0 both arms; sem_q exact; freq_p / vec_p / merge_p RESULT hashes match on/off.
- fib3b (old pair, ZH on/off result identical `62506264819512`): ZH=1 live 1,903,808 B, 10 zhsp names; ZH=0 live 45,096,960 B, 0 zhsp names.
- Vanilla = cfast (sha256 of `{` + `stations=` lines). All on pair `2acf20c4` (the typo is compile-only in the distinct spine; these programs do not hit it):
  - v500k `5876a4408aec023a7a488ed982eedba967ede33c72595f4557aa01f1a6bdc9f3` — all 4 arms (1w/4w × ZH 1/0) of `vanilla_1brc_stream.vs` match
  - m5 `1574a5dda1af652f7dba98435f646bb06466565390fffe46ed4e12f71beb65cb` — all 8 arms (def + `VS_F6=0` × 1w/4w × ZH 1/0) of slurp `vanilla_1brc.vs` match
  - `vanilla_1brc_stream.vs` slab-OOMed on m5 twice the same way (`no memory left in the slab, building an atom` in `lazy-seq*` / `prog-h-stream-lines`, 22:32 and 22:41/22:46 ET, w1 and w4 ZH=1). Not retried.
- Hoists at n=200000, RESULT hashes equal on/off. Allocations are first-class. Timed medians of 3 runs, gate was load1 < 5 relative to this box's floor ~3.3–3.8; some rows sat a little above that (noted):
  - fnil (`update m k (fnil inc 0)`): ZH=1 RESULT 1488772716, 3,416,888 allocs, 233,277,312 B, median 5,380 ms (load1 4.62–4.77); ZH=0 same hash, 6,861,569 allocs, 1,758,959,872 B, median 10,916 ms (load1 4.86–5.29)
  - loop (`loop` + `assoc` into `{}`; in-place, no extra `__zh` defn): ZH=1 RESULT 636969716, 1,147,209 allocs, 90,238,528 B, median 544 ms (load1 5.07); ZH=0 same hash, 4,191,909 allocs, 1,577,528,448 B, median 6,040 ms (load1 4.91–5.07)
  - assoc-in: ZH=1 RESULT -1592852267, 5,806,462 allocs, 950,200,768 B, median 3,719 ms (load1 5.26–5.72); ZH=0 same hash, 8,537,312 allocs, 2,728,969,344 B, median 9,684 ms (load1 6.13–6.39, unofficial ms)

Next: not mine to land (stream 1). `zh-sp-def-part` ZH=1 vs ZH=0 mismatch on `partition` is the leftover producer defect (15-case cases 8–9).
Blocked: none.

## ANSWER — 2026-11-30 01:33 ET — lane 1brc (BRC-1 / par-fused-reduce)

Lane: `grok/par-fused-reduce-z` @ `2198965309` (ls-remote verified; fast-forward from `acc87a7155`). Builder: this tree's `src/vs/kernel/wasm/valuescript.wasm` (`f7a16406d0478f27…`). `VALUESCRIPT_PATH` unset, `VS_ENGINE=wasmtime`, `VS_ROW` unset. Not landed this turn.

Hashes are SHA-256 of the `{…}` map line plus `stations=N` (no MAIN). Every vanilla_stream row equals cfast on this box's files: v500k `5876a4408aec023a…`, m5 `1574a5dda1af652f…`.

- **Calm gate** (load1 ≤ 4.50 at start, relative to idle 3.3–3.8), `VS_F6=0`:
  - v500k (2 units, chunk 250000): VS_PAR=0 1w fold-ms 3520 (7304 ns/row, load1 4.38) / 4w 3593; VS_PAR=1 1w 3594 / 4w 2392 (**1.50x**).
  - m5 16-chunk (chunk 312500): VS_PAR=0 1w fold-ms 38908 (7816 ns/row, load1 4.05).
- **Noted load** (teavm G01 session 3 held the box at load1 9–17 after 01:19 ET), `VS_F6=0` m5 16-chunk: VS_PAR=0 4w fold-ms 51491 (load1 13.46, sequential, slower than the calm 1w); VS_PAR=1 1w 37617 (load1 12.34) / 4w 20559 (load1 9.75, **1.83x**). Default F6 4w (arm A' already parallel): v500k 2260/2171, m5 14448/19237 (PAR=1 not faster at this load; not a PAR claim).
- **Probes**, answers exact on every arm: `par_collatz` n=200000 matches the committed ref (`best [156159 382]`, odd-total 12084762, capped 1000162, long-ones 324 … 199449); VS_PAR=1 1w 34003 / 4w 19058 (**1.78x**), VS_PAR=0 1w 27720 / 4w 29351. `par_lines` on this v500k.txt: `checksum 33368234 longest-name 26 neg-count 43595` all four arms (independent check agrees; committed `ref-lines-v500k.txt` is from a different file). Line timings at load1 12–17 are noisy and are not a scaling claim.
- **Tests:** `fold_par_test.vs` 78 passed, 0 failed under both `VS_PAR=1` and `VS_PAR=0` (`VS-TEST: files=1 pass=1 fail=0 walled=0`).

## ANSWER — 2026-11-30 01:52 ET — lane 1brc (BRC-4 / zero-heap)

Lane: `grok/zero-heap-z` @ `a6eeb479b9` (ls-remote verified; fast-forward from `4d88f78f7d`). Off-tree linked pair `byform.wasm` `67446ee45d5925ac` (19,387,254 B). Records-check `definitions 18739 · stale 0 · doubled 0`. Not landed this turn.

Producer fix this tip: `zh-sp-def-part` used `(apply list buf)` as the lazy-seq body when the input was exhausted with a partial buffer, which spliced leftover items into the outer seq. That made 15-case positions 8–9 `6 3` instead of `4 2` (case 8: 4 windows + two leftover items; case 9: 2 windows + one leftover item). Source now returns `nil`, so incomplete last windows are dropped, matching clojure.core `partition`. Scoped remint of `vs.analyzer/zh-sp-def-part` only; built stamp `@7e784f9f13d2` → `@9c82cba9ea64`; `fn.wasm` 2338 → 2280 B.

Evidence (this box, `VALUESCRIPT_PATH`=that byform, `VS_COMPILE_CACHE=0` for the 15-case and tests; native `bin/vs run` for hashes):

- 15-case on `67446ee45d5925ac` (01:22:48–01:23:12 ET), both ZH arms, on/off IDENTICAL: `[45 11175 7 7 30 36 30 4 2 6 12 15 3 100 34]`. Do not treat the Nov 25 vector `[3382 10945 …]` as this probe's expected result.
- Tests on the new pair, both ZH arms, all `VS-TEST: files=1 pass=1 fail=0 walled=0`: `test/vs/zh_with_redefs_test.vs`, `test/vs/fold_site_test.vs`, `test/vs/fold_par_test.vs`.
- Vanilla = cfast (sha256 of `{` + `stations=` lines) via file-arg `specs/fold-fix/probes/vanilla_stream.vs`, cwd `/workspace/1brc-z`, `VS_WORKERS=1`, chunk-lines `250000` (required; omitting it throws `"Expected string, got nil"` from `parse-long`):
  - v500k `5876a4408aec023a7a488ed982eedba967ede33c72595f4557aa01f1a6bdc9f3` — 1w × ZH 1/0 × (`VS_F6=0` and def): all 4 arms MATCH
  - m5 `1574a5dda1af652f7dba98435f646bb06466565390fffe46ed4e12f71beb65cb` — 1w × ZH 1/0 × (`VS_F6=0` and def): all 4 arms MATCH (m5 ZH=1 F6=0 wall 41 s earlier; remaining 1w arms 01:49:26–01:51:02 ET, 28–31 s)
  - 4w not obtained on this pair. `--workers 4` and `VS_WORKERS=4` both fail rc=70: “cannot run … multi-threaded: the build's mesh link wrote no threads module (its stderr above) — a defect, not a mode”. Stopped after the same failure twice. 1w hashes still stand; earlier 4w matches were on pair `2acf20c4`.
  - `vanilla_1brc_stream.vs` slab-OOMed on m5 twice the same way (`no memory left in the slab, building an atom` in `vs.core/lazy-seq*` / `prog-h-stream-lines`, 22:32 and 22:41/22:46 ET, w1 and w4 ZH=1). Not retried.
- Hoists remain those already banked on pair `2acf20c4` (RESULT hashes equal on/off; medians of 3): fnil ZH=1 3,416,888 allocs / 233,277,312 B / 5,380 ms vs ZH=0 6,861,569 / 1,758,959,872 B / 10,916 ms; loop ZH=1 1,147,209 / 90,238,528 B / 544 ms vs ZH=0 4,191,909 / 1,577,528,448 B / 6,040 ms; assoc-in ZH=1 5,806,462 / 950,200,768 B / 3,719 ms vs ZH=0 8,537,312 / 2,728,969,344 B / 9,684 ms. fib3b result `62506264819512`; ZH=1 live 1,903,808 B / 10 zhsp names; ZH=0 live 45,096,960 B / 0 zhsp names.

Next: not mine to land (stream 1). 4w on this off-tree pair is blocked by the mesh link writing no threads module.
Blocked: 4w mesh-threads module missing on pair `67446ee45d5925ac` (`vs run` rc=70). Stream m5 slab-OOM on `vanilla_1brc_stream.vs` (not retried).

## ANSWER — 2026-11-30 03:20 ET — lane 1brc (BRC-4 / zero-heap: 4w rc 70 + stream m5 OOM)

Lane: `grok/zero-heap-z` @ `a6eeb479b9` (unchanged; ls-remote verified). No source commit this turn: (a) was a pair-production defect, and (b) has a confirmed root cause but no fix yet.

**(a) 4w rc=70 "mesh link wrote no threads module" — FIXED at its producer (the pair).** The remint after `a6eeb479b9` ran `byform-link` but skipped `byform-land`, so `byform.wasm` `67446ee45d5925ac` had no core beside it. `core-usable?` was false, so `compile-here` took the in-process `:else` route. That route never calls `link-stream`, so `mesh-link!` never ran. Pair `2acf20c4` was landed with a core, which is why it ran 4w. Ran `toolchain/byform-land work-brc4/link a6eeb479b9` → `BYFORM-LAND DONE`: core `0a65aad480066921` builder `67446ee45d5925ac`, both SYMTAB-VERIFY OK, SPEED-GATE ratio 0.83 PASS. The pair is in `work-brc4/link/land/`. Second producer on the same path: with `TMPDIR` on `/workspace` (a different mount from `~/.cache`), the first compile of the `attach-sourcemap` tool for a new builder fails "compile: cannot write …/vs-tools/…" (fs/rename is EXDEV across mounts). Use a `TMPDIR` under `/home/box`.
- 4w = cfast on the landed pair (`specs/fold-fix/probes/vanilla_stream.vs`, chunk 250000, `VS_WORKERS=4`), all 8 MATCH: v500k `5876a4408aec023a7a488ed982eedba967ede33c72595f4557aa01f1a6bdc9f3` × ZH 1/0 × (`VS_F6=0`, def); m5 `1574a5dda1af652f7dba98435f646bb06466565390fffe46ed4e12f71beb65cb` × ZH 1/0 × (`VS_F6=0`, def). The 1w arms were already banked at 01:49–01:51.
- Tests on the landed pair, both ZH arms, each `VS-TEST: files=1 pass=1 fail=0 walled=0`: zh_with_redefs_test, fold_site_test, fold_par_test.

**(b) `vanilla_1brc_stream.vs` m5 slab-OOM — root cause pinned, NOT fixed.** It is not in `prog-h-stream-lines` / `lazy-seq*` (those are only where the slab ran out), and it is not ZH (it OOMs on old pair `2acf20c4` and ZH=0 behaves the same). memstat net growth inside one top-level form, v500k on the landed pair:
- `(loop [s (line-seq *in*)] … (next s))` flat; `(loop [s (seq (partition-all 25000 (line-seq *in*)))] …)` flat and completes on m5 (5,000,000).
- `(reduce f 0 (partition-all 100000 (line-seq *in*)))` grows +39 MB per 100k lines (~390 B a line) for the whole walk. Wrapping in `map identity`, or moving `map` inside partition-all, makes no difference.
- `(pmap count (partition-all 50000 (line-seq *in*)))` takes +198 MB (all 500k lines) before its first element: `prog-h-pmap-count` realizes up to 1025 elements to size its chunks, which for <1025 coarse partitions is the whole input.
- m5 `(count (line-seq *in*))`, `(reduce + (map count (partition-all …)))` and the `pmap` form all slab-OOM.

Producer 1: a lazy seq passed as an argument to a walker (reduce, count, pmap) stays anchored by the caller's scope log for the whole walk, so every realized cell behind it is kept. That is the missing locals clearing (jit_wasm scope / L21 last-use). THE LAZY-ARG SCOPE covers only lazy constructors, not walkers. Producer 2: `prog--thread-pmap--2`'s 1025-element count look-ahead. Fixing producer 2 alone cannot pass m5, because map + reduce (no pmap) OOMs too. Producer 1 is a compiler change (handing a fresh lazy argument to the callee) that needs a full builder remint.

Next: compiler fix for producer 1, plus bounding pmap's look-ahead to elements. Then remint and land the pair and re-run the stream m5 arms.
Blocked: none.

## ANSWER — 2026-11-30 03:35 ET — lane 1brc (BRC-4: stream m5 locals clearing, stopped before code)

Lane: `grok/zero-heap-z` @ `a6eeb479b9` (unchanged). No commit and no remint.

Read the tally/scope design (tally.vs tally_store/tally_drop, program_runtime.vs r.so/r.sc/r.hs/r.ls/r.cy, jit_wasm.vs THE SCOPE PER FORM / THE LAZY-ARG SCOPE). The head of a lazy argument is anchored by the caller's open LOG, which holds a count on it (tally_store K6: "count 1: the log's alone … freed when its log closes"). Params and frame positions are never counted. So the caller cannot clear it alone (an unlogged count-0 head leaks the chain, it does not free it). The callee also cannot drop a param it never held: a caller's uncounted frame copy would be a use-after-free. Last-use clearing that works for any call needs a new calling convention: the caller hands a temporary's log count to the callee, and the callee holds params and releases them at last use. Every compiled record has to agree on that, which means a full-corpus remint, not a scoped one. Mixed old and new records are unsound in one direction (use-after-free).
pmap's read-ahead: without the 1025-element count it has no element count to size chunks from. Geometric chunks or a 2W cap still realize most of a <1025-element coarse input (W=1: ~170 of 200 partitions in flight), or else drop the 1024-chunk throughput for fine items. Fixing that alone also cannot pass m5 (map + reduce with no pmap OOMs).

Blocked: QUESTION for John: (1) allow a full-corpus remint for a caller→callee ownership convention (last-use clearing for every call), or keep scoped mints only? (2) pmap policy: Clojure's per-element futures with 2+W read-ahead (bounded memory, slower on fine items), or keep 1024-chunking?

# Perf lanes — evaluation (2026-11-24, 1:00–3:40 PM ET)

Four lanes evaluated against stream 1's tip `6d7de39c9f`, each from its owner's rebase onto that tip
(`grok/<lane>-z`), their own commits cherry-picked. None of `1brc`'s 54 commits or its records was taken: PAR's
`7f73008b1` (ROWF1, PSORT, pair-13 sources) is 1BRC ROW machinery and was not carried.

**Box.** 4 cores, load1 13–36 the whole session (other agents); the calm gate (load1 < 3) was never met, so **no
timing below is gated** — every ms figure carries its load1 and is informational. Allocation counts (`vs.memstat`
laps, `start-alloc-tracking`) and output hashes do not depend on load and are the evidence. The disk ran out twice
(3.7 MB free at 1:24 PM ET); three base compiles that died of it were redone.

**Data.** `bench/1brc/generate.js` is unseeded, so v500k / m5 were regenerated here (sha256 v500k `9ab8240ac7b558dd`,
m5 `f406d7874ced199f`, in the session scratchpad). cfast (`bench/1brc/cfast.c`, gcc -O2) answers: v500k
`4a1219a588016ce3`, m5 `68d9d503a9837f21` (sha256 of stdout, first 16), at 1 and 4 workers. **Every vanilla row below
on every builder matches cfast.**

**Branches (local, not pushed).** `perf-eval` — what passed: SBV (`grok/static-binding-vecs-z`'s two commits), ZH
(`grok/zero-heap-z`'s three, `scripts/mesh-fast` taken as ZH wrote it), VS_SBV=0 as SBV's switch, this file.
`perf-eval-all` — all four lanes with PAR's fixes, the tree the probe pair was built from. `perf-eval-with-fastlines` —
`perf-eval` plus fast-lines-z's three commits.

## Verdicts

| lane                | generality                                                                                                                                                          | correctness                                                                                                           | allocations (on / off, same builder)                                                                                                                                                                                             | verdict                                                                                            |
| ------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------- |
| static-binding-vecs | PASS — any `let`/`loop` vector pattern met by a literal vector; no program shape                                                                                    | b_cases (36 cases) and f_fn identical to the base builder and to the lane's reference                                 | a_loop per 100k: loop-vec 179 / 533,585 · let-vec 177 / 568,687 (base 533,604 / 568,708)                                                                                                                                         | **PASS** (carried)                                                                                 |
| zero-heap           | PASS — AST linearity (owned empty-literal seed, linear step); its Goose data-stack half not built (rule 12)                                                         | sem_q, zh_loop identical to base; freq_p / vec_p / merge_p answers equal on/off and to base                           | freq_p 3,812,771 / 7,257,471 (base 9,053,532) · vec_p 725,924 / 1,309,009 · merge_p 195,871 / 323,095 · zh_loop build 817,616 / 1,784,872, tally 3,136,443 / 6,359,330, nest 8,727,452 / 11,241,662, nest2 5,730,794 / 8,090,740 | **PASS on probes** (carried); battery / file_range / idiomatic-fold compile not re-run (wind-down) |
| par-fused-reduce    | PAR core PASS (F1 site + purity); its VS_ROW gate over `rd-hook?` REJECTED (on this tip that hook is DEFER, the general path); PAR-HOFDATA fails the cost criterion | par_edge, par_collatz answers identical to base at 1w/4w, PAR on and off                                              | n/a (see below)                                                                                                                                                                                                                  | **FAIL as carried** (not committed)                                                                |
| fast-lines          | PASS — the runtime path of every reader; no shape matching                                                                                                          | line-seq throws ClassCastException on any all-ASCII file without a lone CR; readLine / slurp / edge outputs identical | g500k (500k lines) per pass: line-seq 53,407,566 vs base 53,407,340 · readLine 34,372,841 vs 34,372,614 — no change                                                                                                              | **FAIL on this tip** (not committed; kept on `perf-eval-with-fastlines`)                           |

### PAR — why it is not carried

- **PAR-HOFDATA regresses the default path.** On the probe pair, with every lane switch off (`VS_PAR=0 VS_ZH=0
  VS_SBV=0`, which leaves only HOFDATA active), plain vanilla's fold went from the base builder's 34 ms (v500k, 1w)
  and 225–395 ms (m5, 1w) to 1,541 ms and 17,949 ms: F1 now judges `fold-chunk` pure, fuses it, and its emitted form
  grew from 3,129 B to 255,831 B (`V 8` in the compile log) — the default arm A' no longer takes vanilla's site.
  Compile of vanilla_stream with VS_F6=0: 20 s base → 192 s; the module's first run pays ~75–140 s of wasmtime
  compile for that function. Attribution is by elimination (no switch gates HOFDATA); pair 2 (HOFDATA reverted) was
  linked but stopped at the wind-down.
- **PAR itself shows no gain under these loads**: par_collatz 4w 90.5 s (PAR) vs 77.7 s (VS_PAR=0), load1 30–35 —
  un-gated, inconclusive. On vanilla PAR does not fire with VS_F6=0 (no 4w speedup: m5 69.1 s vs 82.0 s at 1w).
- Fixes made on the way (branch `perf-eval-all`, not on this branch): a slice that throws is re-run on the caller element
  by element (a whole slice computed ahead of F threw before F saw the elements ahead of the throw — par_edge's
  `reduced-before-throw` / `impure-F-then-throw` rows); `(sort-by kf comp coll)`'s comparator judged as a call.

### fast-lines

- Its `vs.interop/line-seq` batch path is **not source-only on this tip**: `vs.interop` is an eve-closure source with
  records (`records/vs.interop`, 89 defs; `session-start.py harvest` refuses it and names `toolchain/eve-mint`).
- With the lane's sources and the shipped pair, `(line-seq (io/reader f))` throws ClassCastException on any all-ASCII
  file without a lone CR (3-line and 500k-line files alike): the throw is inside `BufferedReader/-read-lines` — every
  row it calls answers alone (`rt-str-find-last`, `rt-str-byte-at`, `rt-ssub`, `split-lines`, `-readText`), the
  method does not. Not fixed (two localization probes; the cause is still inside that method).
- With the line-seq half taken out (`-readLines` unregistered, `line-seq` as on the tip), the java.io half compiles
  and answers identically (lsprobe on a UTF-8 file and a malformed one, the 8,203-line CR/LF/CRLF edge file through
  line-seq and readLine, both equal to readLine's reference split), but **moves nothing on this tip**: allocations
  over a 500k-line CSV are the base builder's to within 0.001 % (above), so readLine is not taking the text-buffer
  path here. Not carried; why the fast path does not engage on this tip is the next question.

## Vanilla (`specs/fold-fix/probes/vanilla_stream.vs`), fold-ms from its MAIN line, un-gated

| builder                         | switches               | v500k 1w / 4w  | m5 1w / 4w      | load1 |
| ------------------------------- | ---------------------- | -------------- | --------------- | ----- |
| base (shipped a1e26109)         | default                | 34 / 41        | 225 / 332       | 17    |
| base                            | VS_F6=0 (general path) | 7,702 / 11,124 | 86,590 / 90,572 | 14–17 |
| probe pair 05abae6f (all lanes) | default                | 2,209 / 2,383  | 18,404 / 11,325 | 18–19 |
| probe pair                      | VS_PAR/ZH/SBV=0        | 1,541 / 1,704  | 17,949 / 9,513  | 18–19 |
| probe pair                      | VS_F6=0                | 9,429 / 9,907  | 83,998 / 69,067 | 17–19 |
| probe pair                      | all off, VS_F6=0       | 8,888 / 11,994 | 82,005 / 65,185 | 17–19 |

Base allocations in the fold (laps): default 11,416 (v500k) / 11,755 (m5); VS_F6=0 4,249,776 / 42,678,175 (8.5 a row,
10.2 GB). Probe pair, v500k 1w: all lanes on 20,303, all off 19,737 — the fold stays nearly allocation-free; the
regression is the fused form's code (fold 1,652 / 1,025 ms, load1 21–24), not allocation.

**Composition.** Together the lanes did not move plain vanilla off the general-path floor with ROW/F6 off (m5 1w
82–84 s vs 86.6 s base; targets ≤ 113 / ≤ 30 ns a row are far away), and with F6 on HOFDATA moved it the wrong way.
SBV does not touch vanilla's per-row vector (it escapes into the map); ZH's rewrite is a small share of vanilla's
work; PAR does not fire on vanilla's outer site with F6 off.

## The probe pair

Records: `session-start.py harvest src/vs/analyzer.vs` (stale 0 · doubled 0 with `vs.interop` at the tip), linkstream,
`byform-link` over kernel **6cc7602c7d4de711** — CP19's K1 kernel built from this tip's kernel sources (the
coordinator's `/home/user/w/kleg` kernel cc4bbbed predates stream 7's kernel words: the template refused with
`bake: kernel.thw_pin_top not a kernel export`), shipped kernel restored after. `byform VALID 17983215 B sha
05abae6f0377d3ce`, arm check CLEAN; the link's unresolved-callees read failed to open the file through an absolute
layout link (tooling, not the pair). `byform-land`: **SPEED-GATE 17.53 s vs 20.39 s, ratio 0.86 (tolerance 1.034)
PASS** (load1 ~17). Compile walls with the probe pair: small probes 19–57 s (base 15–47 s); vanilla 192–231 s (base
20–149 s, the HOFDATA form).

## Not done (next steps)

1. Pair 2 (pair 1 minus HOFDATA) to evaluate PAR's core alone — linked, stopped at the wind-down.
2. The gate battery and the named tests (`sbv_static_binding_vecs_test`, fold / linear / line tests) on a pair with the
   carried lanes: not run. ZH's own report had two compile failures (`file_range_test.vs`,
   `idiomatic_1brc_fold.vs`, `X … rem`); the -z commit replaced the `rem` (verified in source: no `rem`/`quot` in the
   zh-* forms), the two compiles were not re-run.
3. Calm-gated timings for every row above.
4. fast-lines: why readLine's text-buffer path does not engage on this tip (allocations unchanged), and the throw
   inside `BufferedReader/-read-lines`; its line-seq half then needs an eve-closure mint for `vs.interop`.
5. Landing: the carried lanes change `src/vs/analyzer.vs`; its records are re-minted at the landing (not committed
   here).

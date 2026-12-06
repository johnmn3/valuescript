# Lever A/B verdicts — 3 processes a side, n 100000, quiet box
## main pair 0332e11c97bb8992 → claw pair 351efa220034516f (tree dcc1febbaa8a), 2026-12-03 ~4:45 AM ET
| lever | native geomean | wasmtime geomean | regressed rows (fix in #11) |
|---|---|---|---|
| T2  | ×1.85 | ×2.62 | none |
| P3  | ×1.54 | ×1.74 | none |
| P8  | ×1.19 | ×1.40 | p8-swap-fnlit ×0.91 / ×0.94 |
| P10 | ×1.18 | ×1.14 | kw-eq native ×0.87 (new range bimodal 12.9–25.2) |
| T5 front door | ×1.16 | ×1.14 | t5-char-eq ×0.75/×0.86, t5-eqk-param ×0.90/×0.65, vec-conj wasmtime ×0.72 |
| P7 + str-concat | ×1.31 | ×1.09 | p7-count-ascii wasmtime ×0.71, p7-char-eq wasmtime ×0.59 |
Common thread: char equality (t5-char-eq, p7-char-eq) and keyword-param equality regress — T5 front-door equality path.

CORRECTION (2026-12-03 ~5:10 AM ET): the claw run used a stale ab.wasm (built 05:55 UTC; ab.vs edited 05:58, committed 06:02 in
80391c41db3), whose REGRESSED had no range-overlap test. Recomputed from the TSVs with the committed rule: the only REGRESSED row is
p7-count-ascii wasmtime ×0.71. likely-slower (ranges overlap; re-run with more --runs): kw-eq native ×0.87, p7-char-eq wasmtime ×0.59,
p8-swap-fnlit ×0.91/×0.94, t5-eqk-param ×0.90/×0.65, t5-char-eq ×0.75/×0.86, vec-conj wasmtime ×0.72. Medians and geomeans stand.

CORRECTION 2 (~5:20 AM ET): lever→pair map re-derived from each rows file's commits (ancestry): claw = T2, P3, P10, P8 part 1
(b263fd4a08e). P7, T5 (f71ae9fe9ac, e8f4a5e4f79), P8 part 2, P5 seal, T4, T8 memo, P9 seed are in levers-2, NOT claw. So the
main→claw t5 / p7 rows measured claw's other changes (paths Stage A, P10 ident) on those rows, not P7 or T5. P7 and T5 are judged on
the claw→levers-2 run.

## claw pair 351efa220034516f → levers-2 pair d43e102a9ec9 (rebuilt ab.wasm from 80391c41db3), ~5:15–5:48 AM ET
| lever | native | wasmtime | REGRESSED (non-overlapping) | likely-slower worth a re-run |
|---|---|---|---|---|
| P7  | ×1.99 | ×1.29 | — | — |
| P8 (part 2) | ×1.16 | ×1.26 | — | — |
| T5 front door + chr_eq | ×1.29 | ×0.94 | — | wasmtime t5-eq-call-miss ×0.54, t5-eqk-param ×0.61, vec-seq-walk ×0.86, list-walk ×0.85 |
| P5 seal | ×1.32 | ×1.12 | p5-rest-list wasmtime ×0.88 | p5-hand-vec wasmtime ×0.73 |
| T4  | ×1.08 | ×1.13 | — | kw-lookup native ×0.88, map-get-int native ×0.85 |
| T8 memo | ×1.51 | ×1.54 | protocol-mono native ×0.91 | — |
| P9 seed | ×1.96 | ×1.93 | map-assoc wasmtime ×0.76 | alloc-vec2 native ×0.77 |

## CORRECTION — item D, the object-array slot OOM (re-derived 2026-12-03 ~5:55 AM ET)
Does not reproduce at the current pins. Native (VS_RUN_ENGINE=native, one worker), (aset o (bit-and i 7) [i i]) over 100,000
iterations, 10 passes on one argument array: allocs 268,929 / frees 266,157–270,253 each pass, pages flat at 817 — on main's
pair 0332e11c97bb8992 and on levers-3 63aa10fb255a6be2. The report was against main 9f7d6d5672; the first-cut row itself was
never committed (v2_rows.clj header only), so the repro is the header's shape. Replacements are dropped; item D closes.

## levers-2 pair → levers-3 pair 63aa10fb255a6be2, ~5:56–6:25 AM ET
| lever | native | wasmtime | REGRESSED | likely-slower worth a re-run |
|---|---|---|---|---|
| P5 cursors | ×2.61 | ×2.44 | — | — |
| P2 | ×1.25 | ×1.41 | — | — |
| T9 | ×1.10 | ×1.08 | — | t9-swap-fnlit native ×0.91 |
| P4 | ×1.01 | ×0.93 | — | wasmtime kw-lookup ×0.80, p4-kw-get ×0.90, p4-get3-int ×0.90; native p4-kw-alt ×0.70 — NOT IMPROVED |
| P6 | ×1.03 | ×1.00 | — | NOT IMPROVED (full composition carries "P6's core walk") |
| P9 vec-conj | ×1.03 | ×1.02 | vec-conj native ×0.82 (its own target row) | wasmtime alloc-vec2 ×0.87 — NOT IMPROVED (full composition carries "P9 vec_from_offs") |

## levers-3 pair → full composition pair 08eb915035051988 (claude/determined-galileo-auth95 ecfa870eb28), ~6:50–7:35 AM ET
T1 rows: the full pair with VS_T1=0 → VS_T1=1.
| lever | native | wasmtime | REGRESSED | likely-slower worth a re-run |
|---|---|---|---|---|
| P1 kernel field read | ×1.89 | ×1.87 | record-field native ×0.70, p1-get-field native ×0.84 — its own target rows | wasmtime record-field ×0.72, p1-get-field ×0.66 |
| P6 core walk | ×0.91 | ×0.86 | p6-reduce-fn-map native ×0.82, wasmtime ×0.86 — NOT IMPROVED, slower | p6-reduce-map-vec wasmtime ×0.82 |
| P9 vec_from_offs | ×1.04 | ×1.07 | — | p9-seed-assoc native ×0.91 |
| T1 (VS_T1=1) | ×1.00 | ×1.12 | — | map-get-int native ×0.82, vec-nth native ×0.86, t1-deref-acc wasmtime ×0.83 |
| T3/T6 | ×1.14 | ×1.25 | stored-vec2 native ×0.88 | t3t6-vec1-carry native ×0.73, map-assoc wasmtime ×0.82 |
| T5 (3) | ×1.00 | ×1.09 | — | — (native flat) |
| T8 hoist | ×1.15 | ×1.39 | — | t8-fnval-pass wasmtime ×0.89 |
Noise note: P4's control row (p4-kw-alt, expected flat) moved ×0.70 native / ×1.17 wasmtime at 3 processes a side — single
likely-slower rows at 3 runs are not evidence; every NOT-IMPROVED lever is re-run at 7 processes before a fix is designed.

## SETTLE — main pair 0332e11c97bb8992 → full composition 08eb915035051988, 7 processes a side, ~7:40–8:45 AM ET
The end-to-end verdict for each lever that had a not-improved step (step-wise dips at 3 processes were partly noise).
| lever | native | wasmtime | rows still slower than main (all likely-slower, ranges overlap) |
|---|---|---|---|
| P1  | ×2.01 | ×1.98 | p1-get-field ×0.84 / ×0.74, record-field wasmtime ×0.84 — the lever's own field-read rows |
| P4  | ×1.14 | ×1.20 | kw-lookup native ×0.89 |
| P6  | ×0.96 | ×0.66 | lazy-map-reduce wasmtime ×0.51, p6-reduce-map-vec wasmtime ×0.69, p6-reduce-fn-map ×0.89 / ×0.82 — NOT IMPROVED (owner's fix 470be64297d in flight) |
| P9  | ×1.91 | ×2.14 | map-assoc native ×0.74 / wasmtime ×0.87 |
| T5  | ×1.81 | ×1.90 | t5-eq-call-miss native ×0.75 |
| T3/T6 | ×1.26 | ×1.29 | none |
Open for a fix: P6 (whole lever) and P1's field-read rows; then map-assoc and t5-eq-call-miss if a 7-run re-measure on the landed pair still shows them.

NOISE (same two pairs, same row, two 7-process settles in different rows files): vec-conj native ×0.96 vs ×1.68, map-assoc native
×0.74 vs ×1.00, alloc-vec2 native ×0.91 vs ×1.01. A single row's verdict on this box is not evidence; act on a lever's geomean or a
row that is slower at EVERY step and in every file that measures it. By that bar the open items are P6 (every step and the settle)
and P1's field-read rows (record-field / p1-get-field at lv3→full and in the settle). map-assoc, t5-eq-call-miss, kw-lookup: noise.

## REDS — scope_per_form_test, re-derived on levers-3 63aa10fb255a6be2 (~9:10 AM ET)
31 passed, 3 failed. d7a (2 rows): two more derefs cost 0 class-5 blocks an iteration, not the pinned 2 — the staging block is
gone; the claim (no keep block) holds, the pin is now (<= … 2) (coord/levers-3 0fdf7558e4). d7c: two findings.
1. At 1,000 repetitions the left-over is blocks queued for the batched flush — classes 7–12, ~600 at 1,000 and ~1,650 at
   3,000 but ~670 at 10,000 (bounded, phase-dependent). The pin compares an exact left-over with no flush first; the program
   has no flush row to call (core.vs prog--flush--0 answers nil), so it reads the flush phase.
2. A REAL LEAK in long windows, class 3 (32 B): signed allocs − frees over consecutive tracked windows of the same form
   (n = 10,000 / 30,000 / 10,000 / 60,000 / 10,000 / 10,000 / 30,000) climbs 6,580 → 28,248 → 28,907 → 60,036 → 58,244 →
   58,798 → 60,475: ~21,700 at 30,000 and ~31,100 at 60,000, never given back. Probe:
   scope_per_form's build / nested-inline-keep-form under (tracked …) — the form outer v1 (build 100), nested v2 (build 200).
   Not yet root-caused; next: which class-3 block (a scope frame, a keep, a log entry) and why only past ~10,000 a window.

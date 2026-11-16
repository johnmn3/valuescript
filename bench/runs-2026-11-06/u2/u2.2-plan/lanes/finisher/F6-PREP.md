# F6-PREP — F6-1 / F6-2 application readiness (HB32 seat, wall/F6 split)

Prepared 2026-11-08 (HB36). The rulings are recorded in PLAN.md §8.2 and are
NOT open questions; this file is the execution-readiness record so both items
run the moment the pair-4 regates land, with no re-derivation.

## F6-1 — K-floor model (a): F6-0 fold-door / fold-split measurement

- Ruling (PLAN.md §8.2): K-floor model **(a)** — F6-0's protocol as written
  (Eve fold.cljc:179-191 formula shape). No second model is named anywhere.
- Model constants (L-ENGINE-STATUS readings, its lines 45/146/336):
  K = (max floor (ceil-div N P)); spawn+join priced as swap-us; a partial
  crossing priced as carry-ns; a fused loop's ns/row = element cost.
- Harness, verified present: `lanes/pair3-prep/fold-door.sh` on branch
  claude/vs-1brc-u22-pair3-prep (ls-tree verified HB32 seat) + the maps file
  `maps/fold-split.md` beside it; probe driver `/home/john/j/p3final/land-probe3.sh`
  on J (HB23). The fold-door leg has never run.
- Trigger to file: pair-4 landing + regates green. On pair 3 the measurement
  cannot run: its programs carry the resolution family's trigger shapes
  (root forms holding a 4-element `(reduce …)` wall — HB34's minimal repro),
  and `split` itself is one of the poisoned pair-2-minted records (HB34:
  vs.core prog--fold family + split, 18 of the 79). A pair-3 fold-door run
  would measure the defect, not the engine.
- Deliverable when run: fold-door + fold-split numbers under model (a),
  filed via the job agent (J, bindings (1)/(3)/(4)), banked here.

## F6-2 — pmap-sync re-pin, contract-only (a): §1e semantics rewrite

- Ruling (PLAN.md §8.2): contract-only **(a)** — the combiner binds where
  the engine engages; the standalone 3-arity keeps today's body
  (core.vs:6267-6268 unchanged; NO core behavior change). The VSv1 pin is
  `fin_u6_semantics` (semantics.md:547-549).
- State: the §1e rewrite on (a) is ALREADY IN THE TREE —
  vs/docs/semantics.md §"Parallel dispatch: pmap, pmap-sync, =>>, auto-par>>"
  (lines 544-552) already carries the (a) text: "The 3-arity's combiner is a
  contract, not an input to this engine: pmap-sync's own body accepts it and
  does not use it — the combiner binds where a fold engages the fold engine…
  a standalone pmap-sync call's result is the same vector whatever combiner
  was passed. (This re-pins the U2.1 text…)".
- Remaining application = proof only: run vs/test/vs/fin_u6_semantics_test.vs
  on pair 4 (it pins the standalone behaviour). It belongs to the fix seat's
  pair-4 regate set; if it fails there, the failure is a pair-4 finding, not
  an F6-2 reopening — the ruling stands either way.

## Sequencing (both items)

pair-4 landing (fix seat: re-mint of the 79 pair-2-minted walk-surface
records under the pair-1 builder, harvest, link, land) -> regates ->
F6-0 files -> fin_u6_semantics proof read from the regate run ->
F6 application closed in the finisher's report.

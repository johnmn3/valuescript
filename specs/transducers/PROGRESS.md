# Transducers lane — PROGRESS

Branch grok/transducers-z, cut from the integration tip below. Owner:
transducers seat (successor, 2026-11-26). Landings go through stream 1's
landing lane; this lane builds no pairs and never touches main.

Execution in this tree is cleared: John's confirmation, 2026-11-26 08:41 ET —
"Confirmed — run git/build/test in the transducers tree on J".

## Step 0 — CENSUS at the current integration pin — BANKED 2026-11-26

Provenance: tree /home/john/j/tdz/vs at acc4968589d0e149678e15507d2de5391973eed0
(claude/zealous-lamport-t99phl tip, verified with git ls-remote this run).
All findings are plain-text greps/reads of src/vs/analyzer.vs (16,262 lines),
src/vs/macros.vs (9,298), src/vs/core.vs (22,036), src/vs/main.vs and
scripts/vs-wasm-leg at that pin — no code was executed. records.py check NOT
run this census (execution restriction); no defs count is claimed for this pin.
VSv1 read at ~/src/atom.broker commit e3acd6dad (src/vs/macros.js, 4,185 lines;
docs/auto-par-fuse/).

### What the current tree already has (re-derived, not trusted)

1. **The canonical form exists.** `(rt-reduce CTX SRC XF RF INIT)` is built in
   macros.vs:1468ff for the reduce/transduce spellings and at macros.vs:4208ff
   from an F1 SPEC; auto-explain prints it (macros.vs:5119). This is the U2.2
   §2.5 creation, present in the CP lineage.
2. **The step protocol and descriptors exist.** core.vs carries the descriptor
   stage runner (prog-h-xf-run, prog-h-xf-stepfn, the kind table), rt-afn
   fixed-arity reducing fns (e.g. prog-h-into-rf), completing, and transduce
   with §2.1 completion semantics — into/3's transient arm passes a halt-when
   payload through rf's 1-arity untouched (core.vs:8077ff comment).
3. **F1 + F6 recognition exists and is ON.** analyzer.vs carries the f6-*
   family: f6-s1-top :6221, f6-find-reduce :6309, f6-find-hinted-reduce :6361,
   f6-route-u :5501, f6-pa-cap! :5421 (574 "f6-" hits in analyzer.vs, 180 in
   macros.vs). VS_F6 is on by default (VS_F6=0 turns the fused loops off,
   analyzer.vs:5104). VS_F6_FWD def-elision is present with C-12 semantics
   (analyzer.vs:8428ff). VS_F6_ROUTE_U is off unless =1 and untested per its
   own comment (analyzer.vs:5508). Wart: VS_F6_LINES was deleted as a read
   site 2026-11-24 (analyzer.vs:7106) but is still forwarded in src/vs/main.vs:68.
4. **The fold engine exists.** prog--fold--2/3/4 (core.vs:6927–6952) with
   Eve's three arities; par-xf-apply present (8 refs in core.vs).
5. **F5 aggregation exists.** The agg walk and its census are throughout
   macros.vs (598 "agg-" hits); agg-census-pack feeds the splice barrier.
6. **Splice is ON by default in this lineage.** f5-splice-on? (macros.vs:7511)
   answers on unless VS_F5_SPLICE=0, gated by the allowlist barrier
   (-agg-splice-barrier?, clauses B2/B3/C/D/F/G/U over the analyzer census).
   The header comment (macros.vs:7498ff) records that the barrier landed with
   the switch off in the combined build and the design's six-point criterion
   then passed — the "Landing B flip". This supersedes, FOR THIS TREE, the
   Nov 11 handoff's "splice ships OFF until a landed pair": the flip happened
   here. Coordination note: the attribution lane is pricing the frozen Nov 11
   set's splice group separately; the two facts must be reconciled when its
   disposition lands. Wart: the comment at macros.vs:7863 still describes the
   pre-flip posture ("off unless VS_F5_SPLICE=1"); the function is the
   authority and both splice arms call it.
7. **Native reduce rows exist.** rt-reduce-str / rt-reduce-list (declared
   core.vs:301 as program_runtime rows, used :7240ff): string by characters,
   list by nodes. Generator carriers (lazy-seq-gen, kinds 1–5: range, count,
   iterate, cycle, partition-all window) reduce natively via prog-h-reduce-gen.
8. **`sequence` IS the xv view.** prog--sequence--2 (core.vs:8069) builds an
   xv node: a source cursor (prog-h-xv-cursor) + the descriptor run
   (prog-h-xf-run feeding rt-accpush onto the chunk it fills) + chunk cells
   (prog-h-xv-cells); mapcat stages pause at the pull's quota (core.vs:7591,
   :7693). eduction is present (28 refs in core.vs).
9. **The lazy force protocol is §2.4's.** The LZSQ carrier's state is an LZST
   frame inside an ephemeral atom; lazy-force runs the claim/publish CAS
   (core.vs:1403ff header). Realize-once holds on mesh workers by that CAS.
10. **The U2.2 test battery largely exists** in test/vs/: canonical_form_test,
    fold_par_test, fold_fusion_test, fold_engine_reduced_test, fold_site_test,
    agg_stage_splice_test, agg_splice_barrier_test, auto_par_fuse_test,
    lazy_seq_test. (Presence only — none was run this census.)

### What is absent or different vs the U2.2 design — the lane's build surface

A. **A lazy seq is NOT a view.** It is a per-cell thunk carrier: LZSQ
   [force-closure, atom], one frame per realised step, CONS cells
   (lazy-seq* core.vs:1454ff). Pipelines over lazy seqs build new thunk
   carriers per step (prog-h-hof-lzmap2 core.vs:8105, prog-h-lzpartition) —
   the retained-spine shape. Chunked realisation exists only in the separate
   chunked-node carriers and under `sequence`'s xv node. The §2.4 structure —
   source cursor + transducer run + 32-item chunk cache AS the lazy seq —
   is the central missing piece, and it is this lane's center per the brief.
B. **No line view as split-lines' answer.** str/split-lines answers an eager
   vector of plain strings (core.vs:13279). VS_LINEVIEW is wired as a switch
   (main.vs:68; a door comment at core.vs:19238) but §2.4's cheap line view
   (O(1), a vector to every observer) is not what split-lines returns; the
   fold reaches lines through F6's arm A' (analyzer.vs:7106, :7730).
C. **The VSv1 injest shape is a different mechanism from the tree's stack.**
   VSv1 (macros.js @ e3acd6dad): _transducifyThread :1595 partitions a
   thread's forms into maximal transducible runs; each run becomes one
   `(sequence (comp xf1 … xfn) coll)`; the parallel shapes replace the run
   with par-xf-apply / pmap over (partition-all N coll) chunks. It is a
   macro-time source rewrite with no analyzer classification; its gates are
   the phase-1 cost model and phase-2 purity docs. The current tree instead
   carries its own thread machinery in macros.vs (33 hits: transducify,
   path-thread, auto-par>>) feeding the F1/F6 analyzer stack. Whether the
   stack subsumes the injest shape or loses to it has never been measured —
   that is step 1, and it decides what this lane builds on.

### Next

Step 1 — the head-to-head: VSv1-shape transducification vs the tree's F6
stack on the museum c01 (brc_plain) shape, one builder, hashes = refs.tsv
both arms, allocations/unit primary, times with load1 as information.

## Step 1 — THE HEAD-TO-HEAD — design banked 2026-11-26 (before any run)

Question: on one real fold shape, does the current tree's analyzer stack
(F1/F6 recognition over the pipeline as written) reach the cost of the
VSv1 injest shape (the pipeline rewritten, macro-time, into one composed
transducer over a fold)? This verdict decides what the lane builds on.

Shape: museum c01 brc_plain — lines "Name;-12.3" folded into per-station
[min sum max count] over a persistent map. As written, its run is
`(reduce add-row {} (map parse-line lines))` over
`lines = (str/split-lines (slurp file))`. The maximal transducible run is
the single stage `map parse-line` feeding the fold; add-row is a plain
2-arity reducing fn, not a known combiner, so even VSv1's rewrite keeps
this fold sequential (its parallel arm needs a `^{:combiner}`-class
reducer) — the head-to-head is the sequential fusion question. The
parallel question already has a banked verdict elsewhere (the gated PAR
mechanism loses to F6's own path) and is not re-litigated here.

Arms (one builder: the tdz tree at acc4968589d0, builder = first 16 hex of
sha256 of its src/vs/kernel/wasm/valuescript.wasm; `bin/vs run`, w=1;
museum exec_probe contract: cwd = data dir, hash = sha256 of stdout minus
the #museum line, first 16 hex, must equal refs.tsv — s 20000 rows
dae15b5a9f705e97, m 100000 rows 5adae20359009399; allocations/unit is the
primary number, ns/unit with load1 as information):

- A0 — brc_plain exactly as written, VS_F6=0. The shape with the
  analyzer's fusion off (the museum's own base-set posture).
- A1 — brc_plain exactly as written, default switches (VS_F6 on). The
  current stack on the shape as a programmer writes it.
- B1 — the injest/x>> spelling, default switches: run's fold replaced by
  `(transduce (map parse-line) (completing add-row) {} lines)` — one
  composed transducer over the fold, in this tree's idiom (completing
  supplies the rf completion arity stock transduce asks for; it is one
  call at the end, not machinery). Everything else byte-identical.
- B0 — the injest spelling, VS_F6=0. Control: the transduce spelling
  builds the canonical form in the macro (macros.vs:1468), not via the
  analyzer, so its cost should not depend on F6. If B0 ≈ B1, B's cost is
  definitional; if B0 >> B1, the analyzer is doing B's work too and the
  distinction collapses.
- C1 — the sequence spelling, default switches:
  `(reduce add-row {} (sequence (map parse-line) lines))` — the run as
  the xv view (cursor + descriptor run + chunk cells) with a plain reduce
  over it. This prices the view machinery on the same run.

Both B and C keep the same source (`lines`, the eager split-lines vector)
as A — the shared split-lines cost is census gap B, held constant here,
not this step's variable. A0 is run first through the museum's own run.sh
(base set) as the staging sanity check, and re-run last by the direct
route as a repeatability check (guards the mesh-run cache: if A0's two
readings agree, no cross-arm cache collision is in play).

Verdict rule: if A1 ≈ B1 (allocations/unit within noise), the stack
subsumes the injest shape on this shape and the lane builds on the stack.
If B1 is materially below A1, definitional fusion wins where the analyzer
declines or pays more, and the lane builds the rewrite. C1 locates the
view's price between the two.

## Step 1 — THE HEAD-TO-HEAD — RESULTS + VERDICT, banked 2026-11-26

Provenance: builder c8bc69ea0e1ade17 (tdz tree at acc4968589d0), `bin/vs run`
w=1, museum exec_probe contract, staging /home/john/j/tdz/h2h on J. Every
arm's hash equals refs.tsv at both sizes (s dae15b5a9f705e97, m
5adae20359009399). Allocations (the load-independent number):

| arm | spelling | F6 | @s 20k | @m 100k |
|---|---|---|---|---|
| A0 | as written: reduce over (map parse-line) | 0 | 829,413 = 41.47/u | 4,172,492 = 41.72/u |
| A1 | as written | on | 829,409 = 41.47/u | 4,172,488 = 41.72/u |
| B0 | injest: transduce (map parse-line) (completing add-row) | 0 | — | 4,272,522 = 42.73/u |
| B1 | injest: same | on | 849,437 = 42.47/u | 4,272,516 = 42.73/u |
| C1 | sequence view + reduce | on | 829,409 = 41.47/u | 4,172,488 = 41.72/u |
| A0R | A0 repeated by the direct route | 0 | — | 4,172,492 = 41.72/u |

Guards: A0R is digit-identical to the run.sh A0 reading — the direct route
and the museum route agree, and no cross-arm cache effect is in play. B0 vs
B1 differ by 6 allocations in 4.27M — the transduce spelling's cost does not
depend on the analyzer at all; its price is definitional, as the design
predicted. (One staging artifact en route: run.sh deletes the data dir's
.txt inputs at the end of a run; the first A1 attempt tripped on the missing
input, inputs were regenerated and the re-run is the reading above. Not a
tree defect.)

### Verdict

1. **On the c01 anchor shape, the pipeline layer's net allocation cost is
   ~0 under every machinery.** Analyzer fusion on/off: identical. The xv
   view spelling: digit-identical to the lazy-map spelling at both sizes.
   The definitional transduce: +1.00 allocation/unit MORE than the written
   spelling at both sizes (+2.4%) — its per-element step machinery is the
   only differential any arm shows.
2. **The injest rewrite does not win the anchor shape, and the analyzer
   does not lose it.** brc_plain's 41.7/unit lives in the terms all arms
   share — the eager split-lines source vector and its per-line strings,
   parse-line's substrings and pair vector, add-row's per-row assoc and
   accumulator-vector rebuild. (The differential is measured; that
   decomposition of the shared term is read from the source, not
   separately priced.) Fusing the traversal saves nothing here because
   the traversal is not where this shape spends.
3. **What the head-to-head does NOT decide:** shapes where traversal
   itself allocates per stage — multi-stage pipelines over
   non-materialized sources. The museum already carries that exact pair
   in c07 (map_filter_sum as written vs transduce_xf "as x>> produces",
   over a range), and c15/c20 carry the lazy-source shapes. That is the
   remaining fusion question, and it is now precisely posed.
4. **Consequence:** no VSv1 macro-rewrite port is justified by c01. The
   lane builds on the tree's own stack + the view. The center stays
   census gap A — the lazy seq as a view — because that is where
   traversal machinery demonstrably allocates (per-cell thunk carriers,
   retained spines, the c15/c22 memory deaths), not in fold fusion over
   an already-materialized vector.

Arm probes banked at specs/transducers/h2h/ (brc_xd.vs, brc_seq.vs;
brc_plain.vs is the museum's own file on grok/shape-museum-z).

## Port plan — banked 2026-11-26 (order; each step carries its own proof)

- **Step 2 — finish the fusion question where it is live.** The c07 pair
  (map_filter_sum vs transduce_xf) plus one c20 lazy-fusion shape, same
  protocol (one builder, hashes = refs.tsv, allocations primary). This
  decides whether definitional fusion wins anywhere the analyzer
  declines — i.e. whether any rewrite mechanism belongs in the plan at
  all — before any of it is built.
- **Step 3 — gap A, the center: a lazy seq IS the §2.4 view.** Replace
  the per-cell thunk carrier with source cursor + transducer run +
  32-item chunk cache as the lazy seq's structure, under the layering
  law: stock lazy observables (caching, realized?, identical?,
  side-effect counts) unchanged, proven against the existing
  lazy_seq_test battery plus realization-count probes. Museum proof on
  the c15 shapes (fib_lazy, seq_combinators, lazy_seq_deep — today's
  retained-spine deaths) and c20: hashes = refs.tsv, allocations fall,
  no other category rises. This is a core.vs change through the fast
  loop; any form the session refuses takes the probe-pair route and is
  named as such.
- **Step 4 — gap B: the line view as split-lines' answer.** §2.4's cheap
  line view (O(1) to construct, a vector to every observer) behind the
  VS_LINEVIEW door, priced on c01/c02 — it attacks the shared source
  term every text fold pays, which step 1 showed is the anchor shape's
  actual cost.
- Each step: fast loop only, the change's own tests, records check
  stale 0 · doubled 0, museum proof on one builder, push small. Landings
  via stream 1.

## Step 2 — FINISH THE FUSION QUESTION WHERE IT IS LIVE — design banked 2026-11-26 (before any run)

Question: on multi-stage pipelines over non-materialized sources — where
traversal itself allocates per stage, the case step 1 explicitly did not
decide — does the definitional (transduce) spelling beat the as-written
spelling, and does the analyzer (F6) close the gap on the as-written
spelling?

Shapes (one computation each, spelled several ways — step 1 method):
1. c07 map_filter_sum computation: `(->> (range n) (map #(* % %)) (filter
   even?) (map #(mod % 1000003)) (reduce +))`. NOTE: the museums own
   transduce_xf probe is a DIFFERENT pipeline (different stages, plus an
   into/distinct leg) — it is not this computations transduce spelling and
   cannot answer the question; the pair is built by respelling.
2. c20 iterate_chain computation: `(->> (iterate lcg 1) (map #(quot %
   65536)) (filter even?) (take n) (reduce + 0))` — multi-stage over an
   infinite lazy source.

Arms per shape (one builder c8bc69ea0e1ade17, `bin/vs run` w=1, cwd =
h2h data dir; hash = sha256 of stdout minus the #museum line, first 16
hex, must equal the museum probes refs.tsv hash — map_filter_sum
47c18db64f5c87c8 @s / f7e2dfcc2156d8e1 @m; iterate_chain 0290a96263fea33b
@s / 0ab1a21c04e57547 @m; allocations/unit primary, ns/unit with load1 as
information):
- A0 — as written, VS_F6=0. A1 — as written, default switches.
- B0 — transduce spelling, VS_F6=0. B1 — transduce spelling, default.
  (B for shape 1: `(transduce (comp (map #(* % %)) (filter even?) (map
  #(mod % 1000003))) + 0 (range n))`; for shape 2 the same comp with
  (take n) as the last stage over the iterate source.)
- C1 — sequence spelling, default: `(reduce + 0 (sequence (comp ...)
  source))` (shape 1 as-written reduce has no init; init 0 is the same
  sum over a non-empty range).
- A0R — A0 repeated last (repeatability / cache guard, as step 1).
Sizes: shape 1 s=100000, m=1000000; shape 2 s=20000, m=200000.

Verdict rule: if A1 ~ B1 on both shapes, definitional fusion is a
measured null even where traversal allocates — closed, no rewrite build
belongs in the plan. If B1 is materially below A1 on either shape, price
the differential and name the build it justifies. A1 vs A0 prices what
the analyzer already does for the written spelling; B0 vs B1 tests
whether Bs cost is definitional (step 1 found it was, on c01).

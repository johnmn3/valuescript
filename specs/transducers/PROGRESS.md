# Transducers lane — PROGRESS

## OPERATOR RULING 2026-11-26 ~09:29 ET — TWO PROFILES, BOTH MAINTAINED

John: "Support both profiles, and maintain parallel branches of both,
and maintain both, because we wont know if its a good decision until
much later, downstream decisions. And we may end up marrying the two
methods together later, into one method that leverages both methods."

- Profile A — ANALYZER: branch grok/transducers-z (this branch). The
  F1/F6 recognition stack as it lives in the tree.
- Profile B — REWRITE: branch grok/transducers-rewrite-z, cut from the
  same integration pin (acc4968589d0). The injest/VSv1 auto-par-fuse
  shape as a first-class implementation in the current tree.
- Maintenance law: both branches stay current against the integration
  tip (merge forward, sources only, records re-derived); both keep
  passing the same proofs; neither is deprecated, parked, or
  second-class. When one profile gains a capability, PROGRESS notes
  the other profiles equivalent or that it has none yet.
- The step-1 verdict stands as a MEASUREMENT (c01: profiles tie;
  injest spelling +1.00/unit, definitional). It no longer stands as a
  decision: "no VSv1 port justified by c01" is SUPERSEDED as a gate.
  The rewrite profile is built and maintained regardless of the
  anchor result; the decision is deferred to downstream evidence.

## STANDING NOTES 2026-11-26 (coordinator + John)

- Perf-B: a second perf seat (mailbox perfb/coordinator-updates)
  works the same items in parallel; the first complete handover of
  an item with receipts is the one that lands. This lane pushes
  nothing to perfb/*.
- Timing counts only from an idle box. Allocation counts are the
  primary signal (load-independent); timing lines taken under load
  are informational only.
- Namespace layering (John, 2026-11-26 ~13:20 ET;
  INSPECT-SIMULATOR-PLAN.md §U1 on claude/epic-gauss-plitax): every
  eve feature in VS has three layers — vs.base.<name> (VS's own
  implementation, unchanged; programs/tests never require it), eve's
  vendored implementation in vendor/eve running through eve's VS
  adapters (which require vs.base.*), and vs.<name>, the one public
  API, a facade over eve's namespace keeping every old VS name
  (eve's version wins collisions). Programs and tests require vs.*
  only, never eve.* and never vs.base.*; no new code against
  retired names; never add names to a base — a name missing from
  its facade is reported to the inspector seat (C7), not added
  locally. Bytes are the binary value: the public bytes API is
  vs.bin; never hold binary data as a string, never join bytes with
  str, never cut bytes at str/index-of positions.
- Migration state: CP27 landed (thread layer + emitter fix); the
  later unit (http, region, the kernel binary items, adapter moves,
  net renames, the facades) awaits its eve mint — until it lands,
  eve-backed programs compile eve from source and exceed the 300 s
  cap; that is not a regression. This lane does not rebase onto the
  new pair mid-flight; when the later unit lands, this lane moves
  its requirers to the new names per the write-up's table and
  composes then.
- Eve-first (John's perf directive, 2026-11-26): optimizations that
  can work across all eve targets ship as eve capabilities first —
  including this lane's transducer work wherever it can be expressed
  at the eve level (parfuse carries John's caveat: it may not port,
  given its runtime requirements). Only after the eve-level
  capability exists do we drop to the vs.base layer for further
  VS-specific gains. Byte-handling perf targets the binary path
  (vs.bin, the kernel rows' binary arms); the byte-string path is
  being retired — do not tune it.

## THE MARRIAGE SEAM — standing note for both profiles

The canonical form `(rt-reduce CTX SRC XF RF INIT)` is the shared
target: profile A recognizes source and emits it; profile B rewrites
source into it. Profile Bs output must stay in exactly that form so a
later merger is a composition, not a translation.

Seam findings (banked 2026-11-26):
- SEAM-1 (partial, mid-thread): the seam HOLDS at fold terminals —
  VSv1s phase-4b transduce-direct emits `(transduce (comp ...) f init
  coll)`, and the current trees macro layer builds exactly that
  spelling as the canonical form (macros.vs:1468). It does NOT hold
  mid-thread: VSv1 flushes a run with no fold terminal to
  `(sequence (comp ...) coll)` — the xv view, not the canonical form.
  A later fold over that view reaches the canonical form only if the
  analyzer recognizes the site. Recorded as the seam s known gap.
- SEAM-2 (the lineage is already partly married): the current tree
  contains the rewrite machinery (macros.vs transducify-thread :2685,
  transducify-auto-par :2860, x>/x>>, =>/=>>, auto>>/auto>, the
  auto-walk) AND runs the walk by default over program namespaces
  (analyzer.vs:4371ff; opt-out ^{:vs/auto-walk false}), with the
  analyzer s F1 normaliser claiming reduce-shaped ->> chains BEFORE
  the walk (the U2.2 HOOK retarget, macros.vs:2898ff). The parallel
  shapes (auto-par>>) were deleted in this lineage (CF-D5). So the
  two profiles are not two trees today — they are two routes through
  one tree, divided by the F1 claim. Profile Bs distinct build
  surface is the definitional route standing on its own for
  fold-shaped chains (see Profile B section).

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

## Step 2 — RESULTS + VERDICT, banked 2026-11-26 (profile A branch; protocol = step 1)

Provenance: builder c8bc69ea0e1ade17 (tdz tree at acc4968589d0),
`bin/vs run` w=1, staging /home/john/j/tdz/h2h/work2 on J. Every arms
hash equals refs.tsv at both sizes, both shapes. Allocations/unit
(primary); ns/unit with load1 as information in the run summaries.

Shape 1 — c07 map_filter_sum computation (range source; s=100000,
m=1000000; refs 47c18db64f5c87c8 / f7e2dfcc2156d8e1):
| arm | spelling | posture | @s | @m |
|---|---|---|---|---|
| A0 | as written | VS_F6=0 | 8.46 | 8.58 |
| A1 | as written | F6 on | 12.42 | 14.22 |
| Adef | as written | VS_F6 unset | — | 14.22 |
| B0 | transduce | VS_F6=0 | 4.38 | 4.46 |
| B1 | transduce | F6 on | 4.38 | 4.46 |
| C1 | sequence + reduce | F6 on | 4.38 | 4.46 |

Shape 2 — c20 iterate_chain computation (infinite iterate source;
s=20000, m=200000; refs 0290a96263fea33b / 0ab1a21c04e57547):
| arm | spelling | posture | @s | @m |
|---|---|---|---|---|
| A0 | as written | VS_F6=0 | 62.77 | 61.79 |
| A1 | as written | F6 on | 145.22 | 146.82 |
| Adef | as written | VS_F6 unset | — | 146.82 |
| B0 | transduce | VS_F6=0 | 20.16 | 19.84 |
| B1 | transduce | F6 on | 20.16 | 19.84 |
| C1 | sequence + reduce | F6 on | 62.77 | 61.79 |

Guards: A0R digit-identical to A0 at m on both shapes (8,577,442;
12,358,697). Adef = A1 (digit-identical on itc; Delta 10 in 14.2M on
mfs) — explicit VS_F6=1 is the default posture. B0 vs B1 differ by
<=4 allocations in millions on both shapes — Bs price is definitional,
independent of the analyzer, as on c01.

Discriminator arms (the walk): A0W/A1W = the museum files with
^{:vs/auto-walk false} on the ns form, @m. mfs A0W 8,577,442 =
A0 digit-identical; A1W 14,217,681 ~ A1. itc A0W 12,358,697 = A0
digit-identical; A1W 29,363,289 = A1 digit-identical. The auto-walk
contributes nothing measurable on these files; the whole A1-A0
differential is the F6 route s own cost. (Whether the walk does not
reach bin/vs run programs or its rewrite is allocation-identical here
is not distinguished by this arm; either way it carries none of the
differential.)

### Verdict

1. **Definitional fusion wins decisively where traversal allocates**
   — the case step 1 left open, and the opposite of the c01 anchor.
   The transduce spelling beats the as-written spelling under every
   posture: vs A0 by 1.9x (mfs) and 3.1x (itc); vs the default A1 by
   3.2x and 7.4x. Per the operator ruling this does not gate profile
   B (B is maintained regardless); it prices what B s emission is
   worth on real shapes and what A currently leaves on the table.
2. **Profile A s default route is the most expensive route measured
   on these shapes.** F6 on costs +66% (mfs @m) and +138% (itc @m)
   over F6 off, on chains of the form (->> source (map..) (filter..)
   ... (reduce ..)). On c01 the same switch was a wash. The
   differential is carried entirely by the F6 route (walk excluded
   by digit-identity, above); the mechanism inside the route is NOT
   decomposed by these arms — that decomposition is profile A s next
   measurement, not a claim made here.
3. **The sequence view reaches the definitional price on the range
   source (C1 = B on mfs) but not on the lazy source (C1 = A0 on
   itc, digit-near-identical).** Over an iterate source, sequence +
   plain reduce costs exactly what the as-written lazy chain costs —
   the view s chunk machinery over a per-cell source buys nothing
   until the source itself is a cursor (gap A s territory, from the
   consumer side). The transduce fold does not pay that toll: it
   drives the source directly.
4. What this means for the plan: gap A stays the center build (it is
   the lazy source s shape, and finding 3 is its consumer-side
   evidence). Profile A owes the F6-route decomposition. Profile B s
   first build unit is named in its section below.

Arm probes banked at specs/transducers/h2h/ (mfs_xd.vs, mfs_seq.vs,
itc_xd.vs, itc_seq.vs, mfs_nowalk.vs, itc_nowalk.vs).

## Profile B — REWRITE — stand-up + port census, banked 2026-11-26

Branch grok/transducers-rewrite-z, cut from acc4968589d0; J tree
/home/john/j/tdr/vs; builder c8bc69ea0e1ade17 (same builder as profile
A — the profiles carry comparable numbers from the start).

Opening measurements (c01 protocol, step 1 arms, carried as profile
Bs baseline): the injest transduce spelling on brc_plain reads
42.73 allocs/unit @m (42.47 @s) against the written spelling s 41.72 —
+1.00/unit, definitional (B0~B1). Step 2 prices Bs emission where
traversal allocates: 4.46/unit (c07 shape) and 19.84/unit (c20 shape)
— the numbers profile A s routes are compared against above.

### Port census — VSv1 auto-par-fuse form-by-form vs the current tree

VSv1 read at ~/src/atom.broker commit e3acd6dad, src/vs/macros.js
(4,185 lines) + docs/auto-par-fuse/. The machinery, in pipeline order:
1. `_unwindToSteps` (:2281) — flattens nested call chains and
   threading into [seed, step...]; transducible heads and pipeline
   terminals both unwind.
2. `_classifySteps` (:2328) — groups steps into xf / par /
   split-merge / other over the TRANSDUCIBLES set (:1154), PAR_SAFE
   (:1824), STATEFUL_MERGE_RECIPES (:3230); a purityFn downgrades
   par -> xf (phase 2).
3. `_rewindGroups` (:3323) — emission: phase-1 cost gate (estimated
   seed size vs AUTO_PAR_MIN_SIZE downgrades par -> xf); phase-4
   tree-reduce lookahead (par group + associative reducer); phase-4c
   fold-with-combiner (^{:combiner} reduce parallelises even bare);
   **phase-4b transduce-direct** (xf/par group + terminal
   (reduce f [init]) -> `(transduce (comp ...) f init coll)`;
   (into to) -> `(into to xf coll)`); phase-5 split-merge emission;
   par groups -> par_thread_last (pmap over partition-all); xf
   groups -> xf_thread_last.
4. `xf_thread_last` / `_transducifyThread` (:1645, :1595) — a run
   with no fold terminal flushes to `(sequence (comp ...) coll)`.
5. `_autoWalk` (:3520) + analyzer wiring — walked every top-level
   form by default in VSv1 (analyzer.js, _AUTO_WALK = true);
   x>> / =>> / auto>> / auto-par>> are the user spellings.

The current tree s macro layer CAN express all of it — because the
U2.2 campaign already ported it once, into the native expander
dialect: transducify-thread (macros.vs:2685), transducify-auto-par
(:2860), the fused-thread/path-thread emitters, x>/x>>, =>/=>>,
auto>>/auto>, and the auto-walk (macros.vs:2898ff, header cites the
VSv1 lines it ports), hooked into the analyzer at analyzer.vs:4371ff
and ON by default over program namespaces. Deliberate deviations
recorded in-tree: quoted forms are not walked; the phase-3
nested-call-chain unwinder was not ported (emission shape only);
auto-par>> was deleted as a shape (CF-D5) and the walk s ->> target
retargeted: a reduce-shaped chain is claimed by F1 BEFORE the walk,
every other chain takes the sequential auto>> shape.

So profile B is NOT a from-scratch port. Its build surface, in the
tree s own terms:
- B-1 (first unit): the definitional route for fold-shaped chains —
  transduce-direct as the emission for (->> src xf-steps... (reduce
  f [init])) and the nested-call spelling, i.e. the walk claims what
  F1 currently claims, emitting `(transduce (comp ...) f init src)`,
  which the macro layer builds as the canonical (rt-reduce ...) form
  (seam holds). Priced by step 2: worth 3.2x-7.4x against the current
  default route on the c07/c20 shapes, 1.9x-3.1x against F6-off.
  Includes the phase-1 cost gate posture (unknown-size seeds keep
  their emission) and the D1 escape valves ((no-fuse ...) already
  respected by the walk; ^{:vs/auto-walk false} already exists).
- B-2: parity proofs — the U2.2 battery (auto_par_fuse_test and kin)
  run under the B route as the default for fold chains; museum c07/
  c20/c01 hashes = refs.tsv with allocations at the B prices above.
- Named later units (not built, not parked — sequenced): the
  parallel arms (phases 4/4c/5: tree-reduce, combiner folds,
  split-merge) — in this lineage parallelism is the gated PAR
  mechanism s ground and the banked verdict there (PAR loses to F6
  on the fold shapes measured) stands until downstream evidence
  reopens it; phase 6 interprocedural fusion; phase 3 cross-binding
  fusion (single-use let-elimination — the tree s walk does not do
  it today).
- Capability cross-note (maintenance law): profile A has F5
  aggregation recognition + the splice, and the F6 fold engine;
  profile B has no equivalent of aggregation recognition yet. Profile
  B has the definitional emission for fold chains (B-1); profile A
  reaches the same canonical form only through F1 recognition, at
  the prices step 2 measured. Gap A (the lazy view) belongs to both:
  whichever profile lands it first, the other inherits the
  obligation to match it.

## Revised plan (both profiles; supersedes the port plan below where they differ)

- Profile A: (a) DONE — the F6-route differential is decomposed in
  Step 2b below (banked 2026-11-26); the named candidate fix is
  recorded there, not built inside the measurement; (b) step 3
  gap A — the lazy view — as previously planned; (c) step 4
  gap B — the line view.
- Profile B: B-1 transduce-direct for fold-shaped chains on the fast
  loop, proven on c01/c07/c20 (hashes = refs.tsv; allocations at or
  below the B spellings prices); then B-2 parity battery.
- Both: merge the integration tip forward as it moves; same proofs.

## Step 2b — PROFILE A: THE F6-ROUTE DIFFERENTIAL, DECOMPOSED — banked 2026-11-26

Protocol = steps 1–2 (builder c8bc69ea0e1ade17, `bin/vs run` w=1,
staging /home/john/j/tdz/h2h/{data,work3} on J; every arm of a
computation hash-equal; the full shapes = refs.tsv). Arms: X =
VS_F1=0 VS_F6=0; A0 = VS_F6=0; A1 = VS_F6=1 (the default posture);
B = the transduce spelling, default env. Ladder probes (stage count
varied one at a time over (range n), ->> spelling, n=1,000,000):
f6d_l0 (bare reduce), f6d_l1 (+map), f6d_l2 (+filter), f6d_l3m
(map,map,map), f6d_l3t (the mfs stages + (take (quot n 2))),
f6d_l1f (filter first), f6d_l2m (map,map), f6d_l3n (mfs with named
stage fns), f6d_l3v / f6d_l3s (mfs over a prebuilt vector / a
prebuilt realised lazy seq), f6d_l3e ((reduce + 0 (eduction
(comp ...) (range n)))). Summaries: work3/s3-, s4-, s5-, s6-summary.txt.

### The mechanism, with numbers

1. **Admission is a three-switch AND.** The expensive route engages
   only with F1, F5 and F6 all on. With any one off, the chain site
   compiles exactly as written: X = A0 at every ladder rung
   (digit-identical allocations), and A1 with VS_F5=0 returns
   8,577,442 = A0 to the unit. Two more exclusions, both
   digit-identical at L3: VS_F6_FWD=0 (14,217,698 vs A1's
   14,217,681 — the def-elision carries none of it) and
   VS_F5_SPLICE=0 (14,217,681 = A1 — the agg splice is not the
   carrier). Step 2's walk exclusion stands (the auto-walk's
   rewrite is allocation-identical here in both postures).
2. **It is not the F6 fold emission.** f6-emit's tree-fold form,
   (comb init (fold comb (xf rf) src)), never fires on these
   sites: f6-classify's source gate (f6-src-inline?) requires
   literal range bounds, and (range n) refuses. The canonical
   (rt-reduce ...) is not what runs for a chain-read site.
3. **It is not the descriptor step machinery.** The identical
   stages handed to the compiler as a transducer — the eduction
   spelling, f6d_l3e — price at 4.458 allocs/unit with F1 on in
   BOTH F6 postures (4,458,416 / 4,458,236), digit-level with the
   transduce spelling's 4,458,412, while F1 off pays the generic
   runner's 7.917. The cost lives in what the pipeline produces
   for a site it must READ as a chain of lazy calls, not in the
   step protocol the given-transducer sites run.
4. **Price structure** (allocs/unit over the as-written route,
   n=1M, range source): L0 +0 (4.926 both postures — a bare range
   reduce is never claimed); L1 +0.464; L2 +3.865; L3 (mfs)
   +5.640; L3m +7.081. Per stage, per element ENTERING it:
   stage 1 ~ +0.5 (map) / +1.1 (filter); stages 2–3 ~ +3.3–3.6,
   independent of the stage's kind (stage-2 map +3.31, stage-2
   filter +3.40) and of the stage fn's form (named defns price
   digit-identically to anonymous literals: L3n penalty +5.640).
   Source-independent: the L3 penalty is +5.64 (range), +6.70
   (prebuilt vector), +5.61 (prebuilt realised lazy seq).
5. **A stateful stage breaks the pattern.** Adding
   (take (quot n 2)) as stage 4 raises the penalty to +16.542
   (route total 25.120/unit — the most expensive posture measured
   on any shape). take sits in the agg walk's grammar but outside
   F1's step grammar (map/filter/remove/keep); which sub-route
   carries that shape is not decomposed further here.
6. **The penalty is retention-shaped, not a constant tax.** Per
   unit it grows with n (+3.96 @100k, step 2; +5.64 @1M), and at
   n=10,000,000 the default route TRAPS (rc 134, wasm
   `unreachable`) inside the lazy HOF step path —
   vs.core/prog-h-lzhofstep -> program/prog:frame-create — while
   the as-written route completes at 8.589/unit and transduce at
   4.467/unit, hashes agreeing (336aca9fe0da0e7f). The "fused"
   program still walks per-cell lazy machinery, with a frame
   created in the step loop; whatever it retains grows with the
   traversal.

In-window provenance: the ladder's L3 rung reproduces step 2's
banked A0/A1/B to the unit (8,577,442 / 14,217,681 / 4,458,412),
and run4's itc arms reproduce the c20 banked readings
digit-identically (A0 12,358,697; A1 29,363,289; B 3,967,287 at
n=200,000). Traces (VS_RUNG=why, VS_F5_TRACE) print on the
compiling process and do not reach `bin/vs run`'s stdout — that
instrument is dead on this route; the decomposition above is
measurement-only.

### Named candidate fix (NOT built — banked per the lane's order)

**Route chain-read fold sites to the descriptor fold.** When F1
has read a chain into its SPEC, emit the canonical
(rt-reduce CTX SRC XF RF INIT) with the descriptor as data — the
lowering the view-site path already produces for a given
transducer — instead of the inlined-body loop lowering.
Existence proof, measured above: the eduction spelling of the
identical stages prices at 4.458/unit through this same pipeline.
Expected price if it lands: c07 default route 14.22 -> ~4.5/unit;
c20 146.82 -> ~19.8/unit (the transduce-over-generator reading;
the descriptor fold drives the source directly, and the c20 SPEC's
source is the iterate generator value itself — to be re-measured
when built, not assumed). This is also exactly profile B's B-1
emission reached from the analyzer side: the two profiles would
meet at the seam on this site class, which the marriage note
anticipates. Capability cross-note (maintenance law): profile B
has no equivalent of this candidate yet — B-1 reaches the same
emission only for chains the walk sees (threaded spellings); the
nested-call spelling is F1's ground on both profiles today.

## CORRECTION to Step 2b item 1 — banked 2026-11-26 (during B-1)

F1 was never isolated in the step-2b ladder — arm X had F1 and F6
off together. Isolated in the profile-B tree at the same pin
acc4968589d0 and builder c8bc69ea0e1ade17 (run8/run10 arms):
VS_F1=0 leaves the mfs price digit-identical (14,217,681 @1M). F1
is NOT part of the admission for defn-nested chains. The claimant
is named exactly: f6-direct-top's C-9 rewriting (analyzer.vs
f6-c9-*/f6-direct-*; f6-c9-site :8127, f6-c9-opaque :8163,
f6-direct-walk :8343, f6-direct-top :8372). It runs only inside
the F5 arm — as agg-walk-top's wd step (analyzer.vs:8378ff) or as
f6-c9-top when the form holds a C-9 site but no agg site
(auto-walk-analyze's f5 binding) — it expands the ->> chain itself
(f6-c9-opaque read a thread form as its thread-last expansion),
proves the combiner table op + stage purity, and substitutes the
C-9 emission. F5 off or F6 off leaves the chain as written
(digit-identical at every ladder rung); F1's walk governs
root-level sites and does not reach the defn-nested chain. Items
2–6 of the step-2b mechanism stand.

## B-1 — TRANSDUCE-DIRECT AS THE WALK'S EMISSION (profile B) — banked 2026-11-26

The branch change is sources + their records; the pairs below are
lane proof compiles in a scratch tree, not landings.

Design (three coordinated changes, macros.vs + analyzer.vs):
1. transduce-direct (+ -reduce-terminal): a thread-last chain
   whose steps are ALL transducible (is-transducible?) closed by a
   reduce terminal emits (transduce (compose-xfs steps) RF INIT
   x) — VSv1's phase-4b emission in this tree's dialect. Terminal
   rules: 3-arity (reduce f init) takes the written init; 2-arity
   (reduce f) is admitted only for the combiner roster whose (f)
   is a defined identity — + * bit-and bit-or bit-xor concat
   merge — emitting the FOUR-arity transduce with the identity
   spelled as a literal init form (+ → 0, * → 1, bit-and → -1,
   bit-or → 0, bit-xor → 0, concat → (), merge → nil). min/max/
   conj are NOT admitted ((min)/(conj) do not answer; no
   identity). The four-arity form is required: F1's transduce arm
   (analyzer.vs:4749) takes only count 5; the 3-arity emission
   priced at the generic runner (7.92/unit, pair 2) — measured,
   not assumed.
2. b1-fold-walk (front rewrite): auto-walk-analyze computes
   f0 = (b1-fold-walk form) FIRST; every downstream consumer
   (agg-has?, f1-premark-redefs!, f1-top-name, agg-walk-top /
   f6-c9-top) reads f0. An accepted chain is replaced in the
   SOURCE by the canonical form before any site machinery runs,
   so the pipeline reads it exactly as a hand-spelled transduce.
   Quote / no-fuse / syntax-quote are not entered.
3. Analyzer declines so the chain survives to the walk: f1-walk's
   thread arm returns nil when the thread-last expansion is itself
   a root reduce site; f6-c9-opaque no longer reads a thread form
   as its expansion.
Why the front walk is necessary (measured): an emission made only
at the arrow walk arrives AFTER F1 has read the root form, so the
emitted transduce is never F1-recognised and runs the generic
runner (pair 3: mfs 7.76/unit @s ≈ pair 2's 7.92).

COMPLETION RULE (measured defect, pairs 2 and 4; fixed at the
producer in transduce-direct): a reduce terminal has no completion
step, but transduce calls (f result) when the source is exhausted
— an RF with no 1-arity throws ArityException (museum brc_thread:
RUN-TRIP form 684, rc 1, both pairs). The emission wraps the RF in
(completing f) unless it is provably completion-safe: a bare
symbol of the identity-1-arity roster (+ * min max conj bit-and
bit-or bit-xor merge — (f x) = x), or a fn literal with a visible
1-arg arity. completing's completion is the identity — exactly
reduce's behaviour — so the wrap is unobservable where it is not
needed. + stays bare; add-row takes the wrap (the shape the
hand-spelled brc_xd control proved in step 1).

Proof (probe pairs in scratch tree /home/john/j/tdr-pair/vs,
bin/vs run w=1, exec_probe contract; every arm's hash = refs.tsv;
allocations are the signal — the batch ran at load1 2.9–41.7, so
the ns lines are informational only):
- Pair 4 (byform VALID 17,849,998 B sha b17f9344969bd9af,
  DROPDEL-VERIFY OK; pre-completion-fix): mfs 437,769 @100k /
  4,458,412 @1M (4.38 / 4.46 per unit — digit-identical to step
  2's hand-spelled B, THROUGH THE WALK); itc 3,967,287 @200k
  (19.84/unit, digit-identical); brct rc 1 (the completion
  defect); brc nested control unchanged (41.72, hash ✓).
- Pair 5 (byform VALID 17,864,585 B sha 8bd362f596ce5eb6, verify
  rc 0; the completion fix — harvest records change confined to
  vs.macros/transduce-direct, 17,616 defs stale 0 · doubled 0):
  mfs-s 437,769, mfs-m 4,458,412, itc-m 3,967,287 — digit-
  identical to pair 4; brct-s rc 0, hash dae15b5a9f705e97,
  849,441 allocs @20,000 = 42.47/unit; brct-m rc 0, hash
  5adae20359009399, 4,272,520 @100,000 = 42.73/unit (step 1's B
  prices for the threaded c01 spelling); brc-m control rc 0,
  hash 5adae20359009399, 4,172,492 = 41.72/unit, digit-identical
  to the shipped-builder baseline.
- B-2 parity battery (run under pair 5 with VS_TEST_TIMEOUT=600
  — the runner's own knob, main.vs test-verb; the default 60 s
  compile bound walls on this loaded box on BOTH builders:
  fold_par_test walled identically in the profile-A tree at 60):
  auto_par_fuse PASS, canonical_form PASS, fold_par PASS,
  fold_fusion PASS, agg_splice_barrier PASS, pscr_agg PASS;
  agg_stage_splice FAIL (118 passed, 2 failed) — the IDENTICAL
  tally under the shipped builder in the profile-A tree (control
  run, same bound, no B-1 changes): the 2 failures are
  pre-existing at pin acc4968589d0, not B-1's. Correction banked:
  the U2.2 battery is not green at this pin independent of this
  lane's work (the step-0 census recorded it as presence-only,
  none run).

Capability cross-note (maintenance law): profile A has no
equivalent of the front rewrite — its chain sites still take the
C-9 route at the step-2b prices (14.22/unit on c07 by default).
The step-2b candidate fix and B-1 are the same emission reached
from opposite sides — the seam working as designed. Profile B
still has no aggregation-recognition equivalent (F5 + the splice
remain profile-A-only capabilities).

## Step 3 — GAP A: THE LAZY CARRIER — re-derivation + mechanism — banked 2026-11-26

Provenance: profile-A tree grok/transducers-z @ 3187da80c7 (J
/home/john/j/tdz/vs), integration pin acc4968589d0, builder
c8bc69ea0e1ade17, posture VS_F6=0 w=1; wasmtime 45.0.1, wabt 1.0.39
(repo node_modules leading PATH); museum harness specs/transducers/h2h
(work/data under /home/john/j/tdz/h2h); scratch probes
/home/john/j/tdz/gapA. Every claim below re-derived at this pin.

### The claims, re-derived

- fib_lazy, seq_combinators, lazy_seq_deep pass at s=100k with hashes
  = refs.tsv (fib_lazy 167.24 allocs/unit, seq_combinators 273.90,
  lazy_seq_deep 161.72) and trap rc 134 at m=1M (fib_lazy: "no memory
  left in the slab, building a vector"; the other two wasm
  unreachable). The claim stands as stated.
- Bisection of fib_lazy at 1M (foreground standalone probes):
  components over iterate-inc and the hand-written counter chain
  complete (p1 take/counter 47.80/unit; p2 filter/take/fib-seq 58.95;
  p3 first/nth/pair-iterate 33.00; p5 take/iterate-inc 44.80; p7
  count/take/counter 43.93; p4d count/take/map/iterate-inc 64.80;
  p4e count/take/iterate-inc 40.93). The trapping arms are the
  pair-iterate components under lazy take: p4
  (count/filter/take/map-first/pair-iterate) and p4c
  (count/take/pair-iterate) trap. The consumer is not the
  discriminator (nth over the pair chain completes; count over take
  over non-pair sources completes) — corroborated by the zero-heap
  seat's control (reduce vs a hand loop over the same fib chain:
  allocations and live-byte growth identical, class for class).

### The mechanism — terminal webs (measured)

Chunked-consumption census walks (get-slab-census used-blocks; each
100k chunk consumed by doall, head dropped before the next):

- take/counter: steady +1,099,750 used blocks per 100k steps (~11.0
  blocks/step); the full 1M walk ends at 11,531,250 used vs a 31,227
  baseline. The realised prefix is never reclaimed during the walk.
- take/pair-iterate: ~13.0 blocks/step, and the walk DIES at ~950k
  ("no memory left in the slab, building a vector", inside the pair
  step) — the p4 trap in pure form.
- Per-class composition (reduce/take/counter at 300k, delta over
  baseline): 32 B class +0.99/step, 64 B +8.0/step, 128 B +2.0/step
  ≈ 800 B retained per step for a two-stage chain (two carrier sets
  — frame, atom, surviving state, closures — two cons cells, one
  small block).
- Control: eating each chunk inside a separate defn call changes
  nothing — not unit scoping.

Why nothing frees: a compiled program frees only what an atom's
write replaces (docs/architecture.md, Memory). A realised chain's
links are frame-set-slot stores (the tally's U4/ruleheld arm —
released only by an overwrite); cells and carrier frames are never
overwritten, each web block is held by its predecessor, and the head
carrier is held by the enclosing scope's allocation log. Atom
writes along the way (lazy-force's claim/publish states) free only
what they replace. The tree's own unbounded-generators header
(core.vs) states the consequence: realised cells are never reclaimed
within a process. Independent corroboration: the zero-heap seat's
re-derivation at its pin measured 802 B/step (counter+take), ~1,000
B/step (fib pipeline), ~1,700 B/step (partition/interleave/map
chain), and exonerated the consumer the same way.

### CORRECTION — the view is not the cure for these shapes

Gap A's premise named the per-cell carrier as the gap and the §2.4
view (source cursor + transducer run + 32-item chunk cache, as
`sequence` already is at core.vs:8069) as the replacement. Measured
against the mechanism, the representation is not the discriminator:

- L5: (sequence (map inc) (counter 0)) consumed the same chunked way
  still grows ~8.4 blocks/step steady — the view's own chunk links
  are counted, but they are not the retained mass; the stepped SOURCE
  chain's webs are, and the view's seq face mints chunk cells
  per chunk on top.
- L7: (sequence (map inc) (vec (range 1000000))) consumed via its
  seq face grows ~2.38 blocks/step after the source vector's own
  build — the chunk cells and the take webs over them are frame-set
  links too. §2.4's counted links are the chunk RECORDS; only
  record-level walks (prog-h-reduce-xview) traverse those. Cell-level
  walks (seq/first/rest, take, doall) traverse the U4 links.
- The width pins bar the other direction: pkt_a4_lazy_test pins the
  HOF family at ONE realised item per step over an unchunked source
  (first of map over a hand-written lazy seq = 1 call). A 32-pull
  view for map/filter would run stage fns up to 32x per consumer
  step — an observable change, a layering-law violation. At the
  pinned width 1 a view node's web is no smaller than the carrier
  it would replace.

So: for cursor/chunked sources the machinery already transmits
chunks end to end (lzhofstep's chunk arm, prog-h-reduce-xview),
and for lazy sources the death is retention, not representation.
The claim "replace the carrier with the view and c15 passes at m"
DIES at this pin; the discriminator is the terminal web.

### The cure, its owner, and the exhibits' remaining blockers

The measured cure for a terminal web is a release: one committed
atom write on a passed carrier (reset! of the carrier's slot-2
atom) whose retire cascade drops the state, the cell, and the next
carrier's chain hold, letting the flush free the web. The
zero-heap seat proved it in a hand-written miniature (fib chain:
live bytes plateau ~3.98 MB vs ~250 MB plain at 250k, holding at
1M) and landed it as zh-sp — ANALYZER sites emitting releasing
pipeline variants under VS_ZH, admitted by a linearity proof
(zh-sp-fresh?) — on grok/zero-heap-z @ 0c38c72298, verdict @
476d5b320362. Two facts keep it from closing the exhibits from
this lane:

1. The release is safe ONLY under the linearity proof: a passed
   carrier must never be forced again. A runtime tombstone without
   the proof is observable — a held seq re-walked after a release
   traps (its atom no longer holds a lazy state), and caching,
   realized?, identical? and side-effect counts are the layering
   law's pinned observables. So the cure is analyzer work, not a
   core.vs representation change; zh-sp is not in this lineage
   (grep: no zh-sp / VS_ZH text in this tree) and integrating it is
   the landing lane's, gated VS_ZH.
2. Per the ZH verdict, zh-sp does not reach these exhibits'
   walks: fib_lazy's and lazy_seq_deep's walks sit inside
   vector literals that are their run defns' direct bodies (the
   agg/f6 literal-fn-body gap, stream 1's). seq_combinators'
   bound chains are re-read (take-last / take 5), so only its final
   pipeline is a last-use site at all.

Disposition: the exhibits still trap at m on this tree. Their
blockers are (a) zh-sp's integration into this lineage and (b)
the literal-fn-body reach gap — both outside this lane's build
surface, and (b) is the gap this lane was instructed not to widen
into. What gap A banks is the re-derivation, the mechanism with
numbers, and this discriminator.

### Carrier observables at this pin (proof bar, first half)

- lazy_seq_test: PASS (files=1 pass=1). pkt_a4_lazy_test +
  lazy_map_filter_test: PASS (files=2 pass=2, VS_TEST_TIMEOUT=600 —
  the default 60 s compile bound walls on the loaded box on both
  builders; fold_par_test is the standing control for that).
- Observables those batteries probe, all preserved: caching
  (realised elements kept; rewalks run nothing), realized?,
  identical?, realisation counts and side-effect counts
  (granularity follows the source's chunking: 32 over chunked
  sources, 1 over unchunked; take's output unchunked; sequence
  buffers exactly 1 output at construction).

### Next

Item 4 (gap B — the line view as split-lines' answer, priced on
c01/c02) is next in the lane's order. Gap A leaves one named
follow-up for the coordinator: the exhibits close when zh-sp is
integrated AND the literal-fn-body gap closes; neither is this
lane's build.

## Step 4 — gap B: the line view as split-lines' answer — MEASURED; the flip is refused at this pin (2026-11-26)

### Layer

Per John's Eve-first directive (2026-11-26): a line view that can work
across eve targets ships as an eve capability first; the VS-side
spelling rides vs.bin (bytes are the binary value — never held as a
string, never joined with str, never cut at str/index-of positions;
the byte-string path is retired). What this step measures is the
VS-side representation that already exists in vs.core (the c-speed
U2.2 LV LineView). No program or test here requires eve.* or
vs.base.*; no facade name was added; the eve-side capability is
named as a follow-up at the end, not built in this lane.

### The premise, re-derived (pin acc4968589d0, builder c8bc69ea0e1ade17)

1. The view exists and is observer-complete. LineView (core.vs
   §THE LINE VIEW, :18932ff): a slab struct [leaf lo hi lim] over a
   string leaf; O(1) construction (one struct block, LV-3); line
   offsets filled 32 at a time into a shared registry entry; each
   line's string made once and CAS-published, so identical? holds
   across reads and across walkers; sub-views share the parent's
   cache. count / first / nth / get / conj / peek / pop / print /
   rseq / seq (seqkind 5, the L-SEQPORT port arms) and the parallel
   fold's line-aligned split all dispatch on it.
   line_view_test.vs carries the battery.
2. But split-lines does not answer it. prog--clojure-string--
   split-lines (core.vs:13295) answers rt-cs-split's eager vector
   for a string, deferred-text-range (a FileRange) for a deferred
   text, the range itself for a file-range. line-view-of
   (core.vs:19243) — the door the LV campaign left — has no caller
   in split-lines. The 2026-11-09 speed-unit decision (split-lines
   answers plain strings; pinned by line_view_test.vs's
   split-lines-answers-strings deftest) rested on a measured read
   cost (~52 µs a line; the fold over view lines 4× the fold over
   strings; pair f5cf3b53). Re-derived at this pin below: it stands.
3. In the museum pricing posture (bin/vs run, relative path) slurp
   answers a plain string — the deferred-text / file-range arm does
   not engage — so brc_plain's lines ARE the eager vector. Census
   (probe gapB/census.vs over brc-100000.txt; allocations exact):
   slurp 7; split-lines 127,114 (1.27/line — the line strings plus
   the vector); count 6; the (map parse-line) fold 4,045,431
   (40.45/unit); total 4,172,558 against step 1's A0 4,172,492
   (+66, the census's own measure windows). The split is 3% of
   brc_plain's 41.72; the fold is the price, as step 1 found.

### The price (allocations primary; hashes = refs.tsv in every completed arm)

Arms are the museum probes verbatim except the line source
(gapB/brc_vec.vs, gapB/brc_view.vs, gapB/csv_view.vs on J).

- c01 brc_plain @100k: vector 4,172,488 (41.72/unit — digit-identical
  to step 1's A1; stdout hash 5adae20359009399 = refs m). The view
  arm did not complete inside its 2,400 s wall cap (J load 44 → 5
  across the run; the vector arm's compile + run took ~15 min at
  load ~40) — a cap non-completion, not a time measurement.
- c01 brc_plain @20k: view 1,423,385 (71.17/unit; stdout hash
  dae15b5a9f705e97 = refs s) against the vector's 41.7 class
  (step 1's s reading 835,398). +71%. Guest time 152.6 s against
  the vector fold's ~4 s class at this scale (informational; load).
- c02 csv_project @20k (generated corpus, 20,000 rows): as written
  919,703 (45.99/unit); view spelling 1,610,195 (80.51/unit), +75%.
  Output files byte-identical (sha256 69e892e5… in both arms).
- Read-cost decomposition (gapB/readcost.vs @20k; sources built
  outside the measure; every arm's line-length sum equal, 225,904):
  - count: vector 5; view 152,905 (7.65/line). line-view-count
    forces the offsets scan, and line-view-offs-grow builds the
    offsets vector by rt-vconj per line start — persistent-conj
    path copying, ≈7.6 blocks a start.
  - cold seq fold (reduce + over the seq, summing (count line)):
    vector 34,209 (1.71/line); view 541,415 (27.07/line) — per
    line: the string, its CAS publish into the shared cache (a
    persistent assoc), the registry entry find, the seqkind-5
    port step.
  - warm chunked map fold (run after the seq fold, cache warm):
    vector 22,010; view 875 total (0.04/line). The transducer/map
    path over a warm view is allocation-cheap; its cost is time
    (guest ns 1.67e9 vs 0.26e9, ~6×; informational under load).

### Verdict

The flip — split-lines answering line-view-of — is refused at this
pin on price. On every full-walk museum shape the view costs more
allocations than the vector it replaces (+71% c01, +75% c02) and
far more time, because a full walk pays the view's per-line read
machinery (offsets-by-conj on count; registry find + claim/publish
CAS per cold line) to save a 1.27/line split. The view's win region
is real but is not these shapes: partial reads (first / nth over a
huge text — O(1) construction plus the lines actually read,
against cs-split's whole-text build) and many readers sharing one
cache. The 2026-11-09 decision stands, re-derived. split-lines
keeps its three current arms; nothing in core changes in this step.

### What would change the verdict (named, not built here)

1. Offsets growth on a linear accumulator instead of rt-vconj per
   start: worth ≈6.6 allocs/line on count (152,905 → ~21k at 20k).
   Alone it flips no museum shape — the cold fold dominates.
2. The cold-read publish: a single-walker fold should not pay a
   CAS + persistent assoc per line. That cost is the cache's
   identical?-across-readers-and-threads contract, so cheapening
   it is an LV design question for the c-speed lineage, not a
   local edit.
3. The VS_LINEVIEW runtime reader does not exist in this tree:
   the switch is forwarded as a guest switch (main.vs:68) and read
   by nothing; the door comment's "boot-cell row banked in
   L-CORE-STATUS" is not here, System/getenv does not resolve
   inside vs.core, and no rt-/kr getenv row is bound for core's
   use. Wiring the door's runtime read is a kernel/boot-cell
   piece — stream 1's, by the probe-pair route.
4. The eve-side line-view capability (the layer ruling's first
   home for this shape) is unbuilt; the VS LineView measured here
   is the vs.base-side representation. Reported as a named gap,
   per the layer ruling — no facade name added locally.

### The fast-lines record, re-derived

What this step relies on from the fast-lines bank: slurp +
split-lines is the cheap completion over a real corpus (the seq2
trap is a reader line-seq spelling, not this one). Re-derived at
this pin: the census above (100k lines split eagerly for
127,114 allocations, the whole probe completing; the fold over
the answer is brc_plain's own 41.72). The banked cliff figures
themselves (file-LF readLine ~1,430 B/line vs stream/CRLF shapes
136k–178k B/line) are reader-spelling measurements and were not
re-derived; nothing here rests on them.

### Provenance

Tree grok/transducers-z @ 787626584e (integration pin
acc4968589d0), builder c8bc69ea0e1ade17. Probes and outputs at
/home/john/j/tdz/gapB/ on J (census.vs, brc_vec.vs, brc_view.vs,
readcost.vs, csv_view.vs, gen_csv.vs; csv corpus + outputs in
gapB/csvdata/). J load 44 → 5 across the runs (CP28 and
keyed-state lanes active early, idle late): allocations are
load-independent and are the signal; every ns figure is
informational. Tool versions: the tree's own bin/vs on builder
c8bc69ea0e1ade17; wasmtime from /home/john/tools/bin on J.

### Disposition

Item 4 closes as a correction with priced blockers: the line view
exists and is observer-complete, split-lines answering it is
refused on measured price at this pin, and the changes that would
re-open the question are named above with their prices or their
owners. The lane's four items are complete. Follow-ups owed
outside this lane: the LV read-path prices (c-speed lineage /
stream 1), the VS_LINEVIEW boot-cell reader (stream 1), the
eve-side line-view capability (layer ruling; C7/inspector seat
for any facade name).

## Step 5 — PROFILE A: THE FOLD ROUTE FOR CHAIN-READ REDUCE SITES — banked 2026-11-26

Step 2b left the default route's price decomposed but unclaimed: a written
chain's fold at 14.22 allocations/unit against a 4.458 floor, the claimant
named as f6-direct-top's C-9 rewriting. This step re-derived the prices,
bisected the mechanism to its producer, and routed the site. Pin
acc4968589d0, builder c8bc69ea0e1ade17 throughout; hashes = refs.tsv in
every arm; allocations/unit primary.

**Re-derivation (all five step-2/2b arms reproduce):** mfs A1 (default)
14,217,682 @1M = 14.22/unit; mfs A0 (VS_F6=0) 8,577,442 = 8.58; l3e
(eduction) 4,458,237 = 4.458; itc A1 146.82/unit @200k; itc B (transduce)
19.84/unit @200k.

**The mechanism, bisected (probes in the lane's work7 staging):** the C-9
site machinery's own overhead is ~470 allocations TOTAL (the site spelled
by hand, p_c9, prices 14,218,151 @1M; its rerun body alone, p_redo, prices
14,217,681 — the site's price IS the rerun's). The rerun is not an accident
of size: prog-h-c9-step's checked arithmetic refuses any accumulator that
leaves the immediate-number class — (prog-h-c9-small? 2000000000 62) is
false at this pin, though (bit-shift-left 1 62) is exactly 2^62 — so a
long + fold deopts inside its first slice (~2k elements in), prog-h-fold-site
reruns the whole site, and the rerun body is never re-walked: it lands on
the plain lazy pipeline. The route map, all measured: a ->> chain ending
(reduce F INIT) is claimed by F1 and folds at 4.458 under both F6 postures;
the same chain ending (reduce F) takes the auto>> fused shape at F6=0
(8.58) and the C-9 claim at default (14.22); a nested spelling of the same
chain prices 14.22 under every posture. The splice theory and the
F1-as-switched theory both die digit-identical (VS_F6=0 with VS_F5_SPLICE=0
or VS_F1=0 still prices 8,577,442). The entire +9.76 default-route excess
over the floor is route loss: C-9 steals the site from every cheaper route
and its failure mode lands on the dearest one.

**Correction — the canonical classifier cannot take written chains.** The
named fix's first form spelled the site as (rt-reduce :reduce SRC XF RF
INIT) and offered it to vs.macros/f6-walk-top. Built, harvested, probe pair
VALID — and the price did not move. The gates, read firsthand in macros.vs,
refuse a written chain three independent ways: -f6-pure-fn? admits only a
roster of bare SYMBOL stage fns (a #() stage refuses on purity);
f6-src-inline? reaches (range n) only through -f6-range-lits?, which
requires Long-LITERAL bounds; the f6-lattice range proof requires the same.
The classifier's fold serves literal-bounded, symbol-staged sites (its
hinted witnesses) — by design. The 4.458 floor was never the classifier's
for these sources: it is F1's own SPEC lowering (f1-emit's auto-walk-fold
fallback after f6-produce's offer refuses), reached through F1's eduction
and threaded arms. Step 2b's correction is completed accordingly: the
claimant is the C-9 claim + deopt + rerun, full stop.

**The fix (src/vs/analyzer.vs, +32/−1, layer vs.base):** f6-c9-site's
reduce arm no longer emits the C-9 site for an eligible chain-read site; a
new defn, f6-c9-eduction-form, re-spells it (reduce RF INIT (eduction XF
SRC)) — RF/INIT the site's own elements, SRC/XF the chain's, all raw as
written — and F1's walk claims the eduction site and lowers it through its
SPEC discipline. Eligible: a 4-form site (INIT as written), or a 3-form
site whose code carries a literal identity (codes 1/2 → 0/1, the seeds
prog-h-c9-seed encodes); a chain of no stages has no XF to spell and keeps
the C-9 emission, as do the frequencies/group-by/count arms (untouched).
The session refused the edited forms (E row: make-list / f1-local? do not
resolve in the session's eval context), so the change took procedure
§1.3's harvest + probe-pair route: records 17,612 definitions · stale 0 ·
doubled 0; probe pair byform VALID 17,812,517 B sha b6e5255d0c1acd95,
DROPDEL-VERIFY OK.

**Prices under the probe pair (loads 15.8–20.3; allocations are the
signal):** mfs @1M 14,217,682 → 4,458,412 = 4.458/unit, digit-equal to the
eduction floor; the nested rerun spelling (p_redo) 14,217,681 → 4,458,412;
the nested inline spelling (p_inline) 14,217,866 → 4,458,412. itc @200k
29,363,289 = 146.82/unit, DIGIT-IDENTICAL to baseline: its (take n) stage
is refused by every fold route (recipe "sequential"), the re-spelled site
falls back through the same route it took before — no regression, no gain.
The transduce control is digit-identical (19.84/unit). Parity battery on
the pair: canonical_form, fold_fusion, agg_splice_barrier, pscr_agg PASS
at VS_TEST_TIMEOUT=600; auto_par_fuse and fold_par walled at that timeout
under load 17–32 (fail=0 — a harness wall, not a verdict) and PASS on
re-run at VS_TEST_TIMEOUT=2400; agg_stage_splice reproduces its
pre-existing 118 passed / 2 failed at this pin, digit-identical to the
shipped-builder control.

**Named follow-up (not this fix):** c20's class — a stateful stage makes
every fold route refuse, and C-9's claim then costs 146.82 where declining
the claim would leave the auto>> shape's 61.79. Recovering that is a
claim-policy change (decline C-9 where the fold routes refuse, or a
sequential-recipe fold route), to be priced on its own.
At 10M the routed shape completes: mfs @10M under the probe pair rc=0,
44,663,680 allocations = 4.467/unit — where step 2 measured the default
route trapping (rc 134) at that size.

## Step 6 — PROFILE A: DECLINE C-9 WHERE EVERY FOLD ROUTE REFUSES — banked 2026-11-27

Step 5's named follow-up, built and priced on its own. First re-derived
at 806745f112 (the step-5 pin): itc as written 29,363,289 = 146.82/unit
(hash = refs.tsv @m); with VS_F6=0, 12,358,697 = 61.79 (the auto>>
shape); the transduce spelling 3,967,287 = 19.84. Two new arms: the
eduction spelling of the same chain — (reduce + 0 (eduction (comp
(map #(quot % 65536)) (filter even?) (take n)) (iterate lcg 1))) —
prices 3,967,332 = 19.84/unit: a hand-spelled eduction holding the
full comp folds at the definitional floor under the current compiler.
The nested spelling prices 29,363,289, digit-identical to the threaded
one: C-9 claims both spellings alike.

The refusal chain, in order. (1) F1's step vocabulary (f1-step-kind)
holds map/filter/remove/keep only — (take n) is not a step, so F1's
threaded arm and its eduction view arm refuse the chain. (2) The
canonical classifier's recipe for take is "sequential" (macros.vs
f6-stage-recipe), which the fold refuses. (3) The C-9 chain reader
(f6-c9-chain) peels only step kinds, so with take outermost it reads
zero stages and takes the whole take-chain as the base. (4) Step 5's
eduction re-spell gates on a non-nil XF and refuses. (5) C-9's emission
does not refuse: it claims the site with an empty stage list; the
runtime's checked step deopts when the accumulator leaves the
immediate-number class, and the site reruns as the plain lazy pipeline
— the 146.82. C-9's own header states the intent the zero-stage base
case defeats: take / take-while / halt-when "are no stage of the
chain, so a site holding one stays as written".

**The fix (src/vs/analyzer.vs +25/−1, vs.base).** A predicate beside
the re-spell, f6-c9-refused-stage?: the chain reader read zero stages
and the form it took as the base is a stage call no route's vocabulary
holds — take, take-while, take-nth, drop, drop-while, halt-when,
mapcat, map-indexed, keep-indexed, dedupe, distinct, partition-by,
partition-all, each core-resolved through f6-c9-core? (a shadowed or
redefined head does not qualify). In f6-c9-site's reduce arm, when the
eduction re-spell declines and the predicate holds, the site is
DECLINED (nil — it compiles as written) instead of taking the C-9
emission. Sites over plain bases ((range n), (iterate f s), a var)
keep the emission — C-9's designed case, "any SRC is taken"; eligible
eduction sites and the frequencies/group-by/count arms are untouched.

**Records and pair.** The session's eval context refuses this file's
forms (step 5's E row), so §1.3's route again — under the pipeline
cutover's tools: the harvest composed from session-start.vs's own
partition, bundle and request stream, with the session spawned on the
tool's argv (the driver itself cannot start on J: no host serves the
:proc family — defect posted with the handover), and records written,
stamped and checked by toolchain/records.vs: 17,613 definitions ·
stale 0 · doubled 0 (the changed records are exactly f6-c9-site and
the new f6-c9-refused-stage?). Probe pair by the link's own steps
(records.vs linkstream; the bake-cut template byte-identical to step
5's link, sha 7aa8fae9dc64136b; dropdel dropped 0; pairlink
L 17828845; DROPDEL-VERIFY OK; VALID; unresolved-callees CLEAN; arm
check CLEAN): byform 17,828,845 B sha 23b745a87245ed8c.

**Prices under the probe pair (allocations; hashes = refs.tsv):**
itc @200k 29,363,289 → 12,358,694 = 61.79/unit — the auto>> shape's
price (its VS_F6=0 arm read 12,358,697; delta 3, run wobble), hash
0ab1a21c04e57547 = refs @m; @20k hash 0290a96263fea33b = refs @s.
mfs @1M 4,458,412, digit-identical to step 5 (hash f7e2dfcc2156d8e1);
@10M completes rc 0 at 44,663,680 = 4.467/unit, digit-identical to
step 5's reading. The nested itc spelling is unchanged (29,363,280:
declining it leaves the nested calls, which price where the C-9 rerun
priced them); the transduce control is digit-identical (3,967,287).

**Parity battery on the pair (VS_TEST_TIMEOUT=2400):** auto_par_fuse,
canonical_form, fold_par, fold_fusion, agg_splice_barrier, pscr_agg
PASS; agg_stage_splice reproduces its pre-existing 118 passed /
2 failed, digit-identical to the shipped-builder control — unmoved by
this change.

**Named next step (priced, not built):** the sequential-recipe
eduction re-spell — where the chain reader stops at a refused stage,
read the remaining chain as transducer stages and re-spell the site
over the full comp. The hand-spelled arm prices it at 19.84/unit for
c20's chain, against this fix's 61.79. Its risk is semantic (a stage
head whose transducer form differs from its lazy form wants a
roster-wide parity pass), where the decline's is zero; a separate
change, on its own evidence.

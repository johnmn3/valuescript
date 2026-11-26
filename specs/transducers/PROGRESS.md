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

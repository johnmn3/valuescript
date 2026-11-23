# L-ENGINE STATUS — F6 parallel fold (wave 3)

- Lane: L-ENGINE · branch `claude/vs-1brc-u22-lengine` · worktree `~/workspace/wt/vs-1brc-u22-lengine`
- Base: FETCHED remote tip of `claude/vs-1brc-u22-finish` at lane start:
  **`ef82f0adce03c4dfd2300b71af36f53391f63c94`** (read firsthand via `git fetch` +
  `git rev-parse origin/claude/vs-1brc-u22-finish`, 2026-11-07 ~16:05 ET).
  Carries: the program_runtime.vs paren fix, the L-SEQPORT mint, the collated
  wave-1 splice, L-PORTPASS reconciliation v2, L-EMIT WHY source.
- Operator sequencing override (2026-11-07): waves 2 and 3 implement in
  PARALLEL. Rows that strictly require an unlanded wave-2 deliverable are
  worked to their gate and banked precisely — never faked against an
  unlanded pair.
- validate_in: probe-pair (pair 3, assembled by the finisher); F6-0 static.
  NO pair builds in this lane; heavy legs on J under slot.u22-lengine only.

## Progress

- **2026-11-07 ~16:15 ET** — inventory pass 2 (firsthand reads): PD body (core.vs:6105-6153:
  batches of 32 futures, U2.1 join-drain present, serial branch in
  `prog--thread-pmap-chunks--2`); `prog-h-xf-par-safe?` body (:6772: stage kinds via
  `prog-h-hof-stages` + `rt-xf-kind`, true set {1,2,3,6,7}); stage records are five slots
  (kind · arg · state · count lo · count hi) minted per run/slice by `prog-h-hof-xfprep`;
  `par-xf-apply` body (:19249: routes par-safe → thread-pmap-sync--2 over partition-all
  1024, else `prog--sequence--2`; contract "answers exactly (sequence xf coll)");
  SPL landed (`prog--clojure-string--split-lines` = `(line-view-of s)`, :11944); the line
  view is a struct `(line-view leaf lo hi lim)` with `line-view-subvec` making line-aligned
  subviews sharing the parent's cache entry — F6c-1's view arm is subviews over line
  ranges; semantics.md §Parallel dispatch current text read (:544-583+).
  Eve fold.cljc read: chunk-size integer formula (ns), round-trips probe (10 ms / 512),
  warm!, fold arities (:483-486).
  User programs drive the dispatch via `thread-pmap-chunks` (par_dispatch_drain_test.vs).
- **F6-0 program banked** (`f6_zero.vs` beside this plan's runs dir, commit b1f5c0bf5501):
  swap (batch-32 + 2-unit shapes) and carry (partial = stats map of E entries built on the
  worker), E = vanilla's table size at 500k = **407** (ref-v500k.txt: `stations=407`).
- **J disk is 100% full (474 MB free)** — a full worktree checkout fails. Other lanes'
  trees are not mine to delete. Workaround in place: **sparse worktree** `~/u22-lengine`
  on J (70 MB: vs/scripts, vs/wasm-threads, vs/term, vs/bin, vs/src/vs/kernel/wasm,
  vs/bench); the pair there verifies as **61a516abcfb7** — the installed pair F6-0
  specifies. Session work (vs src!) will need the source dirs added to the sparse set
  as editing starts.
- **v500k.txt (the input) is not on J** (only its sha256 in u2/data/data.sha256); a find
  over this box's workspace is running. (1) and (2) do not need it; (3) does.
- **Operator priority note (Nov 7 ~16:26 ET) noted**: U2.2 is the campaign critical path
  (DaVinci verdict 3.5-7.5× vs ~1.1×; the gap is this work). Settled-decision discipline
  applied: F6-1 (c) OPERATOR-ONLY and F6-2 (b) are banked in this STATUS as named
  remainders routed through the finisher; the lane does not stall on them.
- **2026-11-07 ~16:40 ET — F6-0 DONE** (commit ee60012f1e99): swap-us **222 µs**
  (4-unit dispatch median per-trip 221,739 ns; brackets 189,416 @32 units,
  292,040 @2), carry-ns **97 ns/element** (407-entry partials), element cost
  **19,984 ns/row** (A/B rig new pair fold-ms median 9,992 ms / 500k; J probe
  corroborates 19,308). Floor = **117 rows** via Eve's chunk-size formula;
  arithmetic + provenance in U2.2-CHANGES §4; logs in `u2/f6-0-logs/`.
  Round 1 of the program priced partial CONSTRUCTION on the worker (20.5 ms/trip)
  and was discarded — round 2 prebuilds the partials on main.
  v500k.txt located afterwards at `~/workspace/wt/u22-lfinish-j/…/u2/data/` (local).
  Heavy slot claimed and RELEASED the same hour.
- **2026-11-07 ~17:00 ET — F6c design settled, edits in flight.** Venue note:
  the src registry is SHARED across lanes and serializes (L-WALK was mid-insert
  on analyzer.vs); each `vs src!` gets the lane-standard 900 s timeout, driven
  detached: `.work-lengine/edit-core.sh` (log beside it). Local `vs` wired via a
  node_modules symlink to ~/src/atom.broker's (this box has 93 GB free; J has
  ~200 MB — session work is local, mints stay J/finisher per the WHY precedent).
  Design points banked here so the code's comments stay short:
  - Recipe column: stateless = today's par-safe set {1,2,3,6,7} EXACTLY
    (interpose 14 is sequential — fold-split map F6c-3, verified at source);
    split-merge {16,17}; sequential = rest; `:per-chunk` is a SITE recipe
    (decision (d)), carried by emissions, not a kind. `prog-h-xf-par-safe?`
    becomes `(= (prog-h-xf-recipe xf) :stateless)` — answers preserved
    (bare fn → kind 19 → :sequential → false, as today).
  - Engine dispatch = `prog--thread-pmap-chunks--2` over the slices (its
    parallel arm IS prog-h-par-dispatch as it stands; its serial branch is
    the worker/<2-units guard the mesh requires). Per-slice exceptions are
    CAPTURED by the unit ([code payload] vectors) so the ordered combine —
    not the dispatch — decides: first exception in slice order rethrown;
    a reduced partial stops the combine, discarding later results AND
    exceptions (§2.7's pin); a deopt partial discards everything for the
    caller's rerun thunk (the VS_F6=0 shape is the same artifact).
  - Deopt signal: `prog-h-fold-deopt!` throws an ex-info carrying the
    load-minted atom `prog-h-fold-deopt-mark` under `:vs.fold/deopt`,
    identity-checked by the capture. **Interface offered to L-AGG**: its
    tier loop calls `prog-h-fold-deopt!` on its deopt code; F5a-3's site-level
    deopt reduce and this engine compose (the engine's rerun thunk is the
    site emission's original form).
  - Slice reduce `prog-h-fold-reduce` mirrors prog--reduce--3's walks for
    split's shapes but returns a reduced answer AS the reduced value.
  - `split` arms: vector (subvec), kind-1 Long range (arithmetic slices via
    prog-h-coll-range), line view (line-view-subvec via prog-h-coll-subvec);
    empty → one empty slice; anything else → [coll]. A bare STRING is not
    split (chars ≠ lines); the view is the fold sites' source.
  - K = `(max 117 (ceil-div N W))`, W = available-processors; fold's n
    overrides. fold arities per Eve: 2 = (fold reducef coll) with
    combinef = reducef; seed (combinef) applied once in the combine.
  - par-xf-apply on the engine: :stateless → slices (K) or 1024-chunks
    (unsplittable) via thread-pmap-chunks; :split-merge → stateless prefix
    per slice + ONE sequential pass of the remaining stages over the
    concatenation (widens dedupe/distinct to dispatch, answers unchanged);
    :sequential → today's prog--sequence--2.
  - F6c-7 (pmap-sync re-pin): reading (a) needs NO core.vs body change —
    the combiner binds in the engine path (fold + classifier sites);
    standalone pmap-sync keeps prog-h-pmap-eager and the ignored combiner.
    The row lands as the semantics.md text (§1e) + this note.

## Scope (PLAN §1 L-ENGINE; U2.2-CHANGES §1a F6a, §1d F6c, §1e)

- **F6-0** — K-floor measurement (no source edit): swap-us, carry-ns,
  per-row work on the installed pair; three numbers + floor arithmetic
  written into U2.2-CHANGES **before** F6c is coded.
- **F6a** (macros.vs, beside `auto-walk-fold`) — F6a-1 S1–S4 site classifier
  over CF's canonical form; F6a-2 per-key monoid proof via C-14; F6a-3
  range-lattice proof for `+`/`*`; F6a-4 early-stop veto over the C-10
  recipe column; F6a-5 var-identity emission for the five copied vars
  (`add-row`, `parse-line`, `parse-tenths`, `fold-chunk`, `merge-stats`).
- **F6c** (core.vs) — F6c-1 `split`; F6c-2 run-time K; F6c-3 recipe column
  (`prog-h-xf-par-safe?` becomes its stateless row; existing callers'
  answers must not move); F6c-4 `fold` (`prog--fold--2/3/4` +
  `prog-h-fold-*` beside the pmap family) + the engine on
  `prog-h-par-dispatch` (called as it stands); F6c-5 `par-xf-apply` and
  `=>>` onto the engine (`=>>` keeps its `:per-chunk` site recipe);
  F6c-6 identity seeding, ordered combine, deopt-to-original; F6c-7
  `pmap-sync` combiner re-pin (contract reading).
- **Test** — `vs/test/vs/fold_par_test.vs` (new), brief §4 list whole +
  the `=>>` row (CHANGES amendment 5).
- **Docs** — `vs/docs/semantics.md` §Parallel dispatch text (§1e).

## Decision state this lane codes against (banked, not guessed)

- **S4 set** = auto-par-fuse phase-4 known-associative set
  (`+ * min max conj`, into-shaped merges) — U2.2-CHANGES amendment 4
  (settles PLAN F6-3 reading (b)).
- **`fold_par_test` gains a `=>>` row**; `VS_F6=0` restores the old flush
  for `=>>` exactly as for `fold` — CHANGES amendment 5 + PLAN §8.3 F6-7.
- **`fold` names/home** = `prog--fold--2/3/4` + `prog-h-fold-*` beside the
  pmap family — PLAN F6-4 (a) SETTLED-BY-RECORD.
- **S1 seed** = §2.8 view seed (seed from the view's leaf) — PLAN F6-6
  (a) SETTLED-BY-RECORD.
- **C-14 interface (F6-5)** — BANKED by L-AGG (interim) on
  `claude/vs-1brc-o4c-lagg` @ `6f7537235555`:
  `(vs.macros/agg-recognized? form) → descriptor map | refusal keyword | nil`;
  descriptor keys `:kind :ctx :step :nf :fields :combiner :key :init
  :wrapper`; refusal vocabulary `:agg/no-step-defn :agg/dynamic-var
  :agg/twice-defined :agg/step-shape :agg/combiner-shape :agg/key-shape
  :agg/no-fuse-marked`; `nil` = not a site, keyword = mine-but-refused,
  map = mine. The `no-fuse` mark (`:agg/no-fuse-marked`) is F6a-2's veto.
  C-9 check shape (owner L-AGG, L-ENGINE uses it for its five vars):
  `(if (identical? <var-root-now> <captured-value>) <fused> <original>)`.
- **F6-1 (K-floor swap analog)** — formally (c) OPERATOR-ONLY in PLAN §4.
  This lane runs F6-0 with protocol (a) as specified in the fold-split
  map's F6-0 row and first steps (spawn+join = swap-us; partial crossing =
  carry-ns; fused-loop ns/row = element cost; Eve fold.cljc:179-191
  formula shape) — the only protocol any document specifies; (b) names no
  extra term anywhere. Banked here so the reading is on record.
- **F6-2 (`pmap-sync` re-pin)** — implemented as reading (a)
  contract-only, per the fold-split map's F6c-7 row: the combiner binds
  where the engine engages; a standalone 3-arity call keeps today's eager
  body; `fin_u6_semantics` unchanged. The semantics.md text is written to
  (a). Reading (b) remains the operator's to rule; no F6 site needs it.

## Base inventory (re-grepped at ef82f0ad, 2026-11-07)

- **CF canonical form NOT landed in this base**: `rt-reduce` occurs 0
  times in macros.vs / analyzer.vs. L-WALK's CF row is still in flight
  (finisher's seat). → F6a-1's classifier is written against the fixed
  C-1 contract spelling `(rt-reduce CTX SRC XF RF INIT)` and checked
  against hand-built canonical forms; its wiring into CF's emission
  lands when CF lands. Banked as a gate, not worked around.
- **Switches LANDED** (L-TOOL): `GUEST_SWITCHES` (vs-wasm-leg:1558)
  includes `VS_F6 VS_F6_FWD`; the §1e self-test case for a set switch
  exists (:3848 ff).
- **LV LANDED**: line-view core surface present (core.vs:320 declares
  `line-view-of` etc.). SPL (`split-lines` answering the view) being
  verified in the next inventory pass.
- **core.vs anchors at base**: `prog-h-par-dispatch` :6105;
  `prog-h-par-slices` ~:6170; `prog--pmap-sync--3` /
  `prog--thread-pmap-sync--3` :6298-6299 (combiner accepted and ignored);
  descriptor kind table + `prog-h-xf-par-safe?` :6772 (its true set =
  {1 map, 2 filter, 3 remove, 6 keep, 7 mapcat}); `par-xf-apply` ~:19250;
  mesh hooks + `prog--available-processors--0` at file end. No
  `prog--fold` exists — F6c-4 is greenfield, as the map says.
- **C-14's `agg-recognized?` is NOT in this tree** (L-AGG's dedicated lane
  carries it on `claude/vs-1brc-u22-lagg`). → F6a-2 codes against the
  banked interface line above; the call resolves when L-AGG merges.

## Sequence

1. F6-0 measurement (J, slot.u22-lengine) → numbers + floor into
   U2.2-CHANGES (rule 22) — gates F6c-2's floor constant.
2. F6c-3 recipe column (answers for existing callers pinned first).
3. F6c-1 `split` (vector/range arms; view arm against landed LV),
   F6c-2 K, F6c-4 engine + `fold`, F6c-6 seeding/combine/deopt.
4. F6c-5 `par-xf-apply` + `=>>`; F6c-7 re-pin + semantics.md text.
5. F6a-1…F6a-5 classifier in macros.vs against C-1/C-10/C-14/C-9.
6. `fold_par_test.vs` whole; preflight-mint over edited files; session
   checks per form where the session serves them.
7. REPORT-L-ENGINE.md per done-when row.

NEXT: F6-0 measurement programs; inventory pass 2 (split-lines/LV leaf
access, PD body, kind table exact lines, semantics.md §Parallel dispatch).

## SUCCESSOR PICKUP — 2026-11-07 ~17:19 ET (cold pickup from git + STATUS)

- Predecessor session ended mid-lane; this session picks up from the
  branch + this STATUS + the driver log, firsthand-verified at pickup:
- **Branch tip at pickup: `97dba74eb841`** (three banks past F6-0's
  ee60012f: 65866f2f STATUS/design, 565e2906 F6c-7 + §1e semantics.md,
  97dba74e fold_par_test.vs whole + =>> row). Branch is in sync with
  origin (no unpushed commits).
- **Edit driver ALIVE**: pid 591101 (`bash .work-lengine/edit-core.sh`,
  launched 22:01 UTC / 17:01 ET), detached, healthy. Log at pickup:
  STEP 0 revert OK · 1b OK · 1c OK · 1d OK · 2e OK (saves v3–v6 of
  core.vs) · **2f in flight** (payload f = `split`, anchored after
  prog-h-fold-k). Remaining in the script after 2f: 2g 2h 2i 2j 2k 2l
  3m 3n, repl 4o, 5p 5q, repl 6r, then readbacks (prog-h-fold-slices,
  prog--fold--4) and DRIVER END. Each step ≈ 2.5 min (900 s timeout).
  Successor does NOT start a second editor and does NOT kill mid-step
  (save-corruption hazard); the driver is monitored to completion and
  each step's save verified from the log.
- **Committed vs uncommitted, explicit**: committed = everything
  through 97dba74e (F6-0 numbers, F6c-7 + §1e text, fold_par_test.vs).
  Uncommitted = `vs/src/vs/core.vs` ONLY — the driver's saved steps
  1b/1c/1d/2e so far, more landing per step; committed by the successor
  in step order once the driver ends and the file verifies. The root
  `STATUS.md` in this worktree is a stale keystream-lane file, NOT this
  lane's status — this file is the lane STATUS.
- **/tmp payloads recovered**: /tmp/f6c (a–r, 18 files — the core.vs
  driver's live payloads; the driver reads them by path, copies are
  inert) and /tmp/f6a (h2–h16, 15 files — F6a draft fragments) copied
  into `.work-lengine/payloads/` and committed with this entry, so a
  /tmp wipe no longer loses them (f.vs copy md5-verified identical).
- Venue: session/editing local (this box has the disk; J root was
  ~200 MB free at last bank); mints/pair validation stay on J via the
  finisher exactly as banked — F6a session-eval checks ride the
  finisher's probe-pair validation, never a local session of weight.

NEXT: monitor driver to DRIVER END → verify core.vs (readbacks +
whole-file balance + step-by-step diff review) → commit core.vs in
step order → F6a classifier (macros.vs, against the banked C-1/C-10/
C-14/C-9 contracts; h-payloads reviewed first) → preflight-mint →
REPORT + double declaration.

## CORE DRIVER DONE — 2026-11-07 ~17:42 ET

- edit-core.sh ran to **DRIVER END** (22:41:54 UTC): every step OK
  (0 revert, 1b–2l inserts, 3m/3n inserts, 4o replace, 5p/5q inserts,
  6r replace; saves v3–v18), both readbacks OK (prog-h-fold-slices,
  prog--fold--4). Verified: diff vs base ef82f0ad = +280/−16 on
  core.vs; whole-file paren balance IDENTICAL to base under the same
  scanner (net +1 both — a scanner artifact on a char literal, delta
  0). Committed: **6ff34d80f7cc** (body enumerates the step order).

## F6a ELIGIBILITY AUDIT + PIVOT — 2026-11-07 ~17:45 ET

Ordered by the davinci adjudication (Nov 7 ~17:41 ET; davinci right
on all four points, conceded): audit the F6a classifier's
eligibility conditions against the corrected fusion-safety rule
before the lane's checks ride the finisher's pair validation.

**The corrected rule** (the brief's cache-or-rerun rule, §2.4,
read firsthand): re-running / fusing a source is allowed only for
(1) an `eduction`, Clojure's own re-running reducible, or (2) **a
view that is a temporary of one fused canonical form** — the
analyzer must prove the view expression is the canonical form's
own SRC argument (an inline call), **bound to no local, var or
def**, so neither the view nor any element is reachable outside
the fused loop; and **the stages must pass Unit 1's purity gate**
(`purity-infer`'s proof; a `^:pure` mark alone never licenses a
rerun). Every other reduce of a sequence/lazy view/line view
**walks or fills the cache** — full consumption is necessary but
NOT sufficient: an impure step is itself an observer of
chunk-ahead (32-item) realization, and a held sequence, fully
consumed, still walks its cache.

**Audit of the recovered draft** (greps + firsthand reads over the
f6a/f6c payloads, fold_par_test.vs, this STATUS):

| Condition                                            | Draft state                                                                                                                                                                                                                                                                                                                                     | Verdict                                 |
| ---------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------- |
| Consumption / eager terminal as the bypass condition | **Nowhere encoded** (no consumption, eager, or bypass condition in any payload, the test, or the F6c design text)                                                                                                                                                                                                                               | ✓ the wrong rule was never in the draft |
| Reducer purity                                       | h18: table ops by membership; a hinted non-table reducer only with `inferPurity` = "pure" + the reduced scan                                                                                                                                                                                                                                    | ✓                                       |
| **Stage purity**                                     | h17's recipe reads stage HEADS only (`map`/`filter`/… → :stateless); the stage FUNCTIONS were never purity-proven. Witness: XF `(map #(swap! a inc) …)` with RF `conj`/`min`/`max` classified pre-pivot (no lattice needed for those ops)                                                                                                       | ✗ GAP                                   |
| **Source unreachability**                            | f6-classify accepted any SRC the other arms passed. Witness: a canonical site over a bare-symbol SRC (a held seq in a local/var) with a hint and RF `conj`/`min`/`max` classified pre-pivot — the lattice gates only add/mul                                                                                                                    | ✗ GAP                                   |
| S1 arm (agg)                                         | Seed eligibility is F5a's predicate (L-AGG's C-14 contract); this lane's wrap adds no condition and encodes no consumption rule                                                                                                                                                                                                                 | noted — see remainder below             |
| F6c engine (core.vs, 6ff34d80)                       | Encodes no fusion eligibility: eligibility is the classifier's compile-time gate. Direct `(fold …)` is the public reducers API (an explicit call, r/fold's own contract); `par-xf-apply`'s contract stays "answers exactly (sequence xf coll)"; `split`'s line-view arm reads through subviews SHARING the parent's cache — it bypasses nothing | ✓ no change                             |

**The pivot** (banked in the payloads before the macros driver
runs; the pair-validation ride therefore carries the corrected
condition explicitly, in h21's header text and in the code):

- **NEW h23 `f6-stage-purity` + h23b `f6-xf-purity`**: Unit 1's
  purity gate over each stage's function argument
  (`inferPurity` must answer "pure"); `comp` recurses; a stage
  whose function cannot be proven pure refuses the site.
- **NEW h24 `f6-src-inline?`**: the spelling-level discharge of
  the unreachability proof — a bare symbol (local/var/def), a
  `var`/`var-get`/`deref` read, a quoted constant, or a view
  spelled over a held source REFUSES; a vector, a string, or a
  pure inline call (e.g. `(range …)`, `(split-lines s)` — the
  RESULT is fresh at the site) is the temporary; an inline
  pipeline defers to its own source argument (the last element).
- **h21 `f6-classify` amended**: two refusal clauses — stage
  purity, source unreachability — ahead of the combiner decision,
  and the header states the corrected rule: purity +
  unreachability are the conditions; consumption never is.
- Reason, in one line: the draft's other arms (veto, recipe,
  lattice, hint proof) decide REGROUPING legality; the corrected
  rule adds the two CACHE-SEMANTICS conditions that regrouping
  legality does not imply, and the draft was missing both.

**Named remainder (routed via the finisher)**: S1's seed
eligibility rides F5a's predicate inside L-AGG's descriptor; if
that proof does not itself include the stage-purity +
source-unreachability conditions for the pmap seed, the collation
must add them there — this lane cannot read L-AGG's unmerged
predicate and does not assume it either way.

NEXT: launch edit-macros.sh (30 steps: h2–h24 chain beside
auto-walk-fold) → verify macros.vs → preflight-mint over core.vs +
macros.vs vs base ef82f0ad → REPORT + double declaration.

## LANE COMPLETE — DECLARATION — 2026-11-07 ~18:10 ET

- edit-macros.sh ran to **DRIVER END** (23:05:29 UTC): all 30 steps
  OK, both readbacks OK, zero failed. macros.vs diff vs base:
  +346/−0; the F6 block sits beside auto-walk-fold (f6-walk-top at
  :3595).
- **preflight-mint vs ef82f0ad: core.vs 0 findings, macros.vs 0
  findings.** Two declare fixes banked on the way: 43d48552df41
  (core.vs: the F6c forms' three later-defined helpers) and the
  early `(declare inferPurity)` inside d8525983acca (the h4b
  declare had landed at the F6 block's end, after its uses).
- Tip chain: 6ff34d80f7cc (F6c engine, core.vs) → 5972dd1a37fe
  (F6a payloads + eligibility pivot) → 43d48552df41 (core declare
  fix) → d8525983acca (F6a classifier, macros.vs) → this bank
  (REPORT + STATUS).
- **REPORT: `lanes/L-ENGINE-REPORT.md`** — per-row verdicts, the
  validation record, and seven named remainders routed via the
  finisher (F6-1/F6-2 formal rulings, the pair-3 gate, CF wiring,
  C-9 capture minting, descriptor role coverage, S1 seed
  eligibility inside F5a's predicate).
- The lane declares COMPLETE to its banked gates: every F6 row is
  implemented in source and preflight-clean; everything that
  judges on a pair judges on the finisher's probe pair 3, which
  this declaration unblocks (L-HOOKFWD's wave-3 merge rides behind
  it in plan order).

NEXT: FINISHER — collate claude/vs-1brc-u22-lengine in wave-3 plan
order; pair-3 gate owns the remaining rows.

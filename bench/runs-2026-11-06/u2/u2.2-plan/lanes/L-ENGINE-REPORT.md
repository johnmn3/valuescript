# L-ENGINE REPORT — F6 parallel fold (wave 3)

Branch `claude/vs-1brc-u22-lengine`, base ef82f0adce03 (finish tip at
lane start). Declaration written at tip **d8525983acca**; every row
below names its evidence. Per the lane's banked gates, this lane
claims NO pair results: the session-eval and test rows judge on the
finisher's probe pair 3, assembled after this declaration (pair 3
also judges L-HOOKFWD's rows and L-PSCR's mesh leg, which ride
behind this lane per the pair table).

## Rows

- **F6-0 — DONE** (predecessor, ee60012f1e99). swap-us **222 µs**,
  carry-ns **97 ns/element** (407-entry partials — vanilla's table
  size at 500k), element cost **19,984 ns/row** (A/B rig fold-ms
  median 9,992 ms / 500k; J probe corroborates 19,308). Floor
  **K = 117 rows** via Eve fold.cljc:179-191's formula shape;
  arithmetic + provenance in U2.2-CHANGES §4; logs in u2/f6-0-logs/.
- **F6a-1 classifier — IMPLEMENTED** (macros.vs beside
  auto-walk-fold: `f6-walk-top` → `f6-classify` over the C-1
  canonical form `(rt-reduce CTX SRC XF RF INIT)`, CTX ∈
  {:transduce :reduce :into :run}; S1 via the C-14 contract).
  Emission is `(C INIT (fold C RF SRC))` with the proven-stateless
  pipeline composed into the slice reducer. **Eligibility carries
  the corrected fusion-safety rule** (davinci adjudication, Nov 7;
  the brief's cache-or-rerun rule): stage purity (`f6-xf-purity` —
  purity-infer's proof over each stage's function) AND source
  unreachability (`f6-src-inline?` — the canonical form's own
  inline SRC, bound to no local, var or def) are both required,
  ahead of the combiner decision; consumption is never the
  condition. Audit + two pre-pivot witness shapes + reason banked
  in L-ENGINE-STATUS (2026-11-07 ~17:45 ET section). Wiring of
  `f6-walk-top` into the analyzer's walk lands when CF lands — CF
  is not in this base (`rt-reduce` occurs 0 times in
  macros.vs/analyzer.vs at base); the classifier is written
  against the fixed C-1 contract spelling and that gate is banked,
  not worked around.
- **F6a-2 — IMPLEMENTED against the banked C-14 interface.**
  `(declare agg-recognized? agg-walk-form)` in macros.vs; the S1
  arm classifies/lowers only through them (a refusal keyword or
  nil leaves the form untouched). The deopt interface offered to
  L-AGG is the engine's `prog-h-fold-deopt!` (core.vs), identity-
  checked against `prog-h-fold-deopt-mark`.
- **F6a-3 lattice — IMPLEMENTED** (f6-range-proof /
  f6-vector-proof / f6-lattice): `+` and `*` legal only over proven
  Long elements with no partial overflow under the 2^60 ceiling;
  Doubles refused; unprovable source refused (a run-time overflow
  answer is not a substitute where the lattice is the legality).
- **F6a-4 veto — IMPLEMENTED** (f6-reduced-scan, f6-stage-veto,
  f6-xf-veto over descriptor-spelling kinds: take, take-while,
  halt-when; comp recurses). Decision (d)'s `=>>` per-chunk `take`
  is a site recipe in the engine's column, untouched by this veto,
  per the plan.
- **F6a-5 identity — IMPLEMENTED in the C-9 shape**
  (f6-identity-wrap): the S1 lowering is wrapped in
  `(if (identical? <var-root-now> <captured-value>) fused
  original)` over the descriptor's named role vars (:step
  :combiner :wrapper :nf); the captured value is the root of a
  per-var `<name>__f6cap` capture var whose init the walk
  integration mints beside the site (named collation obligation
  below). Recognition-time refusals (dynamic / twice-defined)
  ride agg's `:agg/dynamic-var` / `:agg/twice-defined`.
- **F6c-1 split — IMPLEMENTED** (core.vs `split`): vector by
  subvec, kind-1 Long range arithmetically, line view by
  line-aligned subviews sharing the parent's cache; empty → one
  empty slice; anything else → [coll]. A bare string is not split.
- **F6c-2 floor — IMPLEMENTED** (`prog-h-fold-k`): runtime
  K = max(117, ceil-div N W), W = available-processors; fold's n
  overrides.
- **F6c-3/F6c-5 recipes — IMPLEMENTED** (core.vs):
  `prog-h-xf-kind-recipe` (the recipe column as data: stateless =
  today's par-safe set {1,2,3,6,7} exactly; split-merge {16,17};
  sequential = rest; interpose 14 sequential per the fold-split
  map), `prog-h-xf-recipe`, `prog-h-xf-par-safe?` re-pinned to the
  column's stateless row (answers preserved), `prog-h-xf-span`,
  `prog-h-fold-apply-chunks`, and `par-xf-apply` rewritten on the
  engine (stateless → slices or 1024-chunks via
  thread-pmap-chunks; split-merge → stateless prefix per slice +
  one sequential pass over the concatenation; sequential →
  prog--sequence--2).
- **F6c-6 combine/deopt semantics — IMPLEMENTED**
  (`prog-h-fold-slices`): engine dispatch is
  prog--thread-pmap-chunks--2 over the slices (W = 1 is the
  engine, not a fallback); per-slice exceptions captured as
  [code payload] and decided by the ordered combine — first
  exception in slice order rethrown; a reduced partial stops the
  combine, discarding later results and exceptions; a deopt
  partial discards everything for the caller's rerun thunk; the
  seed (combinef) is applied ONCE, as the combine's first value.
- **F6c-7 pmap-sync — SETTLED as reading (a), contract-only**
  (predecessor, 565e2906): the combiner binds in the engine path;
  standalone pmap-sync keeps its eager body; semantics.md §1e
  written; no core.vs body change was needed.
- **fold_par_test.vs — AUTHORED WHOLE** (predecessor, 97dba74e),
  including the amendment-5 `=>>` row. Its run judges on probe
  pair 3 (gate below).

## Validation in this lane

- Both edit drivers ran to DRIVER END with every step's save in
  the log and readbacks OK: core.vs (edit-core.sh, saves v3–v20),
  macros.vs (edit-macros.sh, 30 steps, saves to v31).
- Diffs vs base: core.vs +281/−16 (incl. the declare fix),
  macros.vs +346/−0. Whole-file paren balance identical to base
  under the same scanner (delta 0).
- **preflight-mint vs ef82f0ad: core.vs 0 findings, macros.vs 0
  findings** — after two declare fixes, both banked (43d48552df41:
  the F6c forms' three later-defined helpers; d8525983acca: the
  early `(declare inferPurity)`).
- No mints, no pair runs, no session evals of weight in this lane
  (banked commitments (a)–(c)); heavy venue untouched this session
  (F6-0's J legs were the predecessor's, slot released same hour).

## Named remainders (routed via the finisher)

1. **F6-1** (K floor's swap analog): formally operator-only in
   PLAN §4. F6-0 ran the only protocol any document specifies (a)
   and its numbers now exist (222 µs / 97 ns / 117). The formal
   ruling remains the operator's; nothing in the implementation
   waits on it.
2. **F6-2** reading (b) (re-pinning pmap-sync's own body): the
   operator's to rule; reading (a) is implemented; no F6 site
   needs (b).
3. **Pair-3 gate**: fold_par_test.vs whole + the F6-door
   measurements judge on the finisher's probe pair 3. Unblocker:
   finisher collation of this branch in wave-3 plan order.
4. **CF wiring**: `f6-walk-top`'s call site in the analyzer's
   walk lands with CF (L-WALK); the C-11 order (FWD recording →
   F1/CF sites → arrow walk → agg arm) is the integration's.
5. **C-9 capture minting**: the walk integration mints each
   `<name>__f6cap` var (init = the var's root read at unit load)
   beside an S1 site, deduplicated by name.
6. **Descriptor role coverage**: the identity wrap checks the
   role vars L-AGG's descriptor names (:step :combiner :wrapper
   :nf). If the merged descriptor does not expose all five copied
   vars of the S1 shape, the collation extends the C-14 line so
   it does.
7. **S1 seed eligibility**: rides F5a's predicate inside the
   descriptor; if that proof does not itself include the
   stage-purity + source-unreachability conditions for the pmap
   seed, the collation adds them there (flagged in STATUS at the
   pivot bank; this lane neither assumes nor duplicates it).

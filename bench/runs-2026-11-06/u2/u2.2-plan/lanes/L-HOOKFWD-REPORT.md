# L-HOOKFWD REPORT — completion declaration

Lane L-HOOKFWD (U2.2 wave 3, run in parallel per operator order Nov 7 2026).
Branch `claude/vs-1brc-u22-lhookfwd`, base `ef82f0adce03c4dfd2300b71af36f53391f63c94`
(fetched remote tip of `claude/vs-1brc-u22-finish` at lane start).
Commits: `0237c3144819` (opening STATUS) · `eda16ea962da` (HOOK, macros) ·
`1ff2956efe0a` (HOOK+FWD, analyzer) · this report's commit (test + STATUS + report).
Every push verified on the fetched remote ref. The program_runtime.vs paren fix is
untouched; no program_runtime.vs splice was needed by this lane.

## Per done-when row (PLAN §1 L-HOOKFWD; validate_in: probe pair 3 for both rows)

**Row 1 — no `->>` expansion contains `pmap-sync`/`partition-all`: REMAINDER (pair 3).**
Source side is complete and closed by construction: the auto-walk's `->>` arm now
writes the sequential `(auto>> …)` call directly, `expand-auto-par-thread-last` and
its dispatch are deleted, and no code path in the tree writes an `auto-par>>` form
from a `->>` (the shape's remaining mentions are comments and the deleted shape's
own tests). The done-bar itself greps EXPANSIONS, which are a compile product.
Unblocker: the finisher assembles probe pair 3 from the collated tree and runs the
expansion grep over the walked corpus.

**Row 2 — `grep -c 'estimate-seed-size' vs/src/vs/macros.vs` = 0: MET.**
Output as printed: `0`. The estimator, the gate (`-gate-fires?`), both expanders,
and the `m-auto-par-min-size-get/set` state pair are deleted in `eda16ea962da`
(the state pair named in the edit: its only readers were the gate and
auto-explain's classification; no src/test caller remained; the sibling
`m-auto-par-chunk-size` state is untouched, the flush machinery reads it).
`toolchain/serving-names.txt` and `vs/.unresolved-callees` were swept in the same
edit: neither carried any deleted name (grep-verified — nothing to remove).

**Row 3 — hostless `thread-last` ≤ 1.1 × `transduce`: REMAINDER (pair 3).**
This is a pair-3 measurement and no pair exists yet. The source precondition is
in: a fold-shaped `->>` is claimed by F1 (below), and every other `->>` takes the
sequential `auto>>` expansion — the same transducify machinery `transduce`
lowers through — so no parallel or seed-estimate path remains between the two.
Unblocker: pair 3 + the pair-3 bench (finisher's).

**Row 4 — `auto_par_fuse_test`'s "inverts" clause retired: NO REFERENT (banked
precisely, no edit fabricated).** At base the file is 57 lines with exactly two
deftests (T1.1 `auto-fuse-pipeline-absent`, T1.2 `auto-fuse-escape-valve-no-fuse`);
neither mentions inversion, and `git log --all -S 'inverts' --
vs/test/vs/auto_par_fuse_test.vs` is empty — the clause has never existed in any
ref available to this lane. If it lands later on another lane's branch, retirement
is a one-clause edit at collation (finisher's, inside pair 3, before L-ENGINE
sequences its pair-3 work).

**Row 5 — `def_elision_world_test.vs`: WRITTEN; its observations are REMAINDER
(pair 3).** The file is in this branch at `vs/test/vs/def_elision_world_test.vs`:
the proved world (`def-elision-world-test`: `lines` from `(str/split-lines text)`,
one fold, later checks only through `eval`/`var-get`/`resolve`/`alter-var-root`),
a redefined-`lines` world (`def-elision-world-redef-test`) that must refuse, and a
tail namespace whose arrival discharges the refusal unit inside the same compile.
Not yet observed anywhere: the `VS_F6_FWD=why` print
(`F6-FWD def-elision-world-test/lines`, and its absence for the redefined name),
the `VS_F6_FWD=0` silent-and-equal compile, and the runtime bars (live blocks
across the def ≤ +1; split-ms ≤ 1 ms) — the bars measure L-ENGINE's F6 door
serving the fold, so they land with pair 3 + the door. Unblocker: pair 3.

## What was built

**HOOK (CF-D3: the normaliser learns the threaded shape; CF-D5 (iii)).**

- macros.vs (`eda16ea962da`): the cost gate and the `auto-par>>` shape deleted as
  itemised under row 2; the walk's `parallel?` parameter is retained (signature
  stability) but selects no parallel target; never deleted, per plan:
  `path-thread`, `transducify-thread`, `transducify-auto-par`, the flush-* group
  machinery (L-ENGINE's engine target).
- analyzer.vs (`1ff2956efe0a`): `f1-thread-last-expand` reads a core `->>` form as
  its thread-last expansion (pure clojure.core insertion semantics), gated by
  `f1-core-head?`'s symbol check (`f1-thread-form?`). `f1-has?` tests a `->>` form
  as its expansion; `f1-walk` walks a `->>` form's expansion (no site → nil → the
  form is left for the arrow walk, which writes `auto>>`); `f1-site`'s reduce
  chain expands a `->>` source in place. Both shapes — whole-form
  `(->> X (map g) (reduce F INIT))` and seed-position
  `(reduce F INIT (->> X (map g)))` — are one site under the unchanged purity gate
  and symbol check. The whole-program hook ruling comment (:3804ff) is rewritten
  to the retargeted truth; the C-11 per-root-form order (FWD recording → F1/CF
  sites → arrow walk → agg arm) is stated at `auto-walk-analyze`.

**FWD (CF-D3: analyzer-side post-pass over recorded edges; C-12 vocab).**

- `f6-fwd-note-form!` runs beside `f1-note-def!` in `auto-walk-eligible?` for
  every root form of a program namespace, walked or not, busy or not. Per-unit
  edge table held in atoms (`f6-fwd-unit`, `f6-fwd-table`, `f6-fwd-verdicts` —
  state in atoms, values swapped; no journals, no counters on headers): definition
  events (`def` vs `defn`, counted separately — a defn's `(def name (fn …))`
  expansion double-note lands in both and the defn event vetoes), `:dynamic`/
  `:redef` rebinds (via `f1-meta-rebind?`), fold reads (a site recognised exactly
  as `f1-walk` recognises it — same skip set, same emit-names gate — whose seed
  is a bare symbol resolving to the def and not bound in the site's locals), and
  plain reads (any other evaluated occurrence of the def's name; `quote` /
  `syntax-quote` / `(var …)` / `(declare …)` subtrees and the def's own name
  position are not reads).
- `f6-fwd-discharge!` fires at unit close: an `(ns …)`/`(in-ns …)` root form, or
  a root form of another namespace. A def is proved — entered in
  `f6-fwd-verdicts`, the record the F6 door reads — when it has exactly one
  plain-`def` event, no `defn` event, no rebind, ≥ 1 fold read, and read count =
  fold count (a fold's seed occurrence counts in both). `VS_F6_FWD=why` prints
  `F6-FWD <ns>/<name>` per proved def at discharge; `=0` is off; unset is on
  (`f6-fwd-read`, the `f1-on?` pattern, read once). A name a later unit defines
  but does not prove is struck from the verdicts.
- Design correction, banked: F1's verdict table cannot carry these facts for
  plain data defs (a `(def lines (str/split-lines text))` notes verdict "unknown"
  — its init is no fn literal — indistinguishable from a rebind's "unknown"), so
  the record tracks its own def events and rebind flags rather than reading
  verdicts.
- Known boundary, named: discharge needs a unit-close event. Inside one compile,
  ns forms and namespace switches close units (in a suite compile, the next
  file's forms close the previous file's unit). A process whose LAST unit is
  never followed by another form discharges only if its driver calls
  `f6-fwd-discharge!` — the exported entry is the unblocker if the pair-3 gate
  shows the test world's print missing on a single-unit compile.

**Map-incomplete finding (routed to the finisher):** auto-explain's
`-explain-meta` classified `(auto-par>> …)` through the deleted gate; the arm is
deleted with the shape in `eda16ea962da` (the head falls through to "unknown"),
and its header comment corrected. Tests pinning the deleted shape/gate, for
pair-3 disposition: `l06_c6_auto_explain_test.vs` (the gate's explain
classification), `auto-par-fuse-tree-reduce-test.vs` (:85 comment),
`auto-par-thread-last-parallel-test.vs`, `cc_auto_03_test.vs`,
`auto_macros_test.vs` (the deleted shape's own tests).

## Validation in hand (no pair exists; nothing below is a pair result)

- preflight-mint (`vs/bench/runs-2026-11-06/u2/tools/preflight-mint.py`, base
  `ef82f0adce03`): **0 findings** — analyzer.vs: 15 new names, 0 deleted;
  macros.vs: 6 deleted, 0 new. (The 15 = 11 new fns + 4 atoms; the 6 = the
  deletions itemised under row 2.)
- Whole-file paren/bracket balance scans (strings/comments stripped) on
  analyzer.vs, macros.vs, and the test file: net depth 0, never negative.
- Done-bar grep row 2 printed above; residual-reference greps for the deleted
  names show only the naming comments in macros.vs.
- Editing note: repo AGENTS.md prefers `vs src!` for .vs files; this lane's
  edits are exact-text replacements under the lane brief's discipline, each
  covered by the balance scan and preflight above. Per repo rules the lane did
  not mint analyzer.vs/macros.vs and ran no pair, cut, or suite — collation and
  pair gates are the finisher's.

## Remainders, consolidated

1. Rows 1, 3, and 5's observations — unblocker: probe pair 3 (finisher assembles
   it from the collated wave-1+2+3 tree in plan order; this branch is ready to
   merge).
2. Row 4 — no referent at this base; a one-clause edit at collation if the
   clause lands elsewhere first.
3. The deleted shape's test collisions (five files, listed above) — finisher's
   pair-3 disposition.
4. The last-unit discharge boundary — `f6-fwd-discharge!` is exported for a
   driver call if the gate needs it.

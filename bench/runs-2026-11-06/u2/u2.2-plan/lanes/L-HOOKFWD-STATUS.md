# L-HOOKFWD STATUS — the `->>` hook retarget, cost-gate deletion, def-elision proof

Lane: L-HOOKFWD (wave 3, run in parallel with waves 2/3 per operator order Nov 7 2026).
Branch: `claude/vs-1brc-u22-lhookfwd`. Worktree: `~/workspace/wt/vs-1brc-u22-lhookfwd`.
**Base: `ef82f0adce03c4dfd2300b71af36f53391f63c94`** — the fetched remote tip of
`claude/vs-1brc-u22-finish` at lane start (ls-remote verified; the finisher is live and
pushing, this base is the recorded start point). Carries: the program_runtime.vs paren
fix, the L-SEQPORT mint, the collated wave-1 splice. Collation + pair gates: the
FINISHER's (branch claude/vs-1brc-u22-finish); this branch stays mergeable, small
commits.

## Contract (PLAN.md §1 L-HOOKFWD; maps/canonical-form.md HOOK + FWD — the operative

## plan-areas copy; U2.2-CHANGES rows HOOK/FWD)

Rows: HOOK, FWD. FWD has exactly one owner: this lane.

Done-when (PLAN §1):

1. No `->>` expansion contains `pmap-sync`/`partition-all` (done-bar grep over expansions).
2. `grep -c 'estimate-seed-size' vs/src/vs/macros.vs` = 0.
3. Hostless `thread-last` ≤ 1.1 × `transduce` (pair-3 measurement).
4. `auto_par_fuse_test`'s "inverts" clause retired (this lane edits that test;
   L-ENGINE sequences after it inside pair 3).
5. `def_elision_world_test.vs` (new): `VS_F6_FWD=why` prints `F6-FWD <ns>/lines`;
   live blocks across the def ≤ +1; split-ms ≤ 1 ms; later `eval`/`var-get`/`resolve`/
   `alter-var-root` each see the vector of lines; a redefined `lines` refuses;
   `VS_F6_FWD=0` silent and equal.
   validate_in: probe-pair (pair 3) for both rows.

Decisions of record this lane works under:

- **CF-D3** (PLAN §8.2): FWD lives **analyzer-side** — post-pass over recorded edges,
  `f1-note-def!` precedent; C-11 fixes edge recording in the analyzer hook, first per
  root form (FWD edge recording → F1/CF sites → arrow walk → agg arm).
- **CF-D5** (PLAN §8.5, default (iii)): `expand-auto-par-thread-last` dies with the
  walk's use — a user-typed `auto-par>>` stops expanding.
- **C-12**: `VS_F6_FWD` vocab — on under the proof / `why` prints / `0` off; readers
  follow the `f1-on?` pattern (System/getenv, read once).
- Lessons (§6): deleted names come off `toolchain/serving-names.txt` and
  `.unresolved-callees` in the same edit; declare forward references; run
  `tools/preflight-mint.py` before any corpus mint; compiler rows validate on probe
  pairs, never on session behaviour.

## Base-state inventory (grep/read at base ef82f0ad, this lane's first step)

- macros.vs pre-HOOK state intact: `-estimate-seed-size` ×3 hits (defn + comments),
  `-gate-fires?`, `expand-auto-par-thread-last` :2831 (gate → sequential /
  transducify-auto-par), `expand-auto-par-thread-last*` :2928 (the walk's `->>` arm
  writes the `(auto-par>> …)` CALL), `m-auto-par-min-size` state :547-553.
- analyzer.vs: F1 as landed by U2.1 — `f1-site` recognises `(reduce F INIT CHAIN)` and
  `(transduce XF F INIT X)` only (no `into` arm; L-WALK's CF widening is not in this
  tree under any spelling — `rt-reduce` grep = 0 in analyzer/macros). `f1-note-def!` /
  `f1-verdicts` present (verdicts keyed by qualified name, never reset in-process;
  redefinition → "unknown"). Hook order today: F1 first, then the arrow walk
  (`auto-walk-analyze`).
- FWD: no existing site (grep `F6_FWD`/`F6-FWD`/`def-elision` = 0 at base, as the map
  says). Nearest machinery: `f1-note-def!`/`f1-verdicts` + `f1-on?` getenv precedent.

## Sequence

1. HOOK macros side: delete `-estimate-seed-size`, `-gate-fires?`,
   `expand-auto-par-thread-last`, `expand-auto-par-thread-last*`; the `auto-walk-list`
   `->>` arm writes the sequential `(auto>> …)` call; `auto-par>>` dispatch removed
   from expand-by-name (CF-D5 (iii)); `m-auto-par-min-size` state deleted, named in
   the edit. Serving-names/.unresolved-callees swept in the same edit.
2. HOOK analyzer side: F1 learns the threaded shape — a core `->>` form is
   thread-last-expanded syntactically (pure insertion, no auto-par machinery) and
   walked by F1 (whole-form shape); `f1-site`'s reduce CHAIN walk treats a `->>`
   source by expanding it in place (seed-position shape). Purity gate and symbol
   check unchanged. Hook comment updated (C-11 order made explicit).
3. `auto_par_fuse_test` "inverts" clause retired.
4. FWD analyzer side: `VS_F6_FWD` read (`f6-fwd-mode`, `f1-on?` pattern); per-unit
   edge recording beside `f1-note-def!` in `auto-walk-eligible?` (C-11: recorded
   before the form's sites are walked); discharge at unit end — proved defs into
   `f6-fwd-verdicts`, `why` prints `F6-FWD <ns>/<name>`; refusal on redefined /
   ^:dynamic / non-fold readers (verdict machinery's own facts).
5. `def_elision_world_test.vs` written to the done-when spec.
6. preflight-mint over analyzer.vs + macros.vs; done-bar greps run and banked.
7. Pair-3 runs (rows 1, 3, 5's runtime bars) are REMAINDERS until the finisher
   assembles probe pair 3 — banked precisely at declaration, not fabricated.

## Log

- ~~16:10 ET — lane opened. Base recorded (above). Plan + operative CF map + CHANGES
  rows read in full. Base-state inventory done (above). Worktree checkout arrived
  incomplete (72,287 tracked files missing — the `worktree add` checkout was cut
  short); full restore running detached (~~/workspace/lhookfwd-restore.log).
  NEXT: verify restore; macros-side deletion edit.
- Restore completed: 72,287 files restored, 0 deletions pending.
- **HOOK macros side DONE — commit `eda16ea962da`, push-verified.** Deleted:
  `-estimate-seed-size`, `-gate-fires?`, `expand-auto-par-thread-last`,
  `expand-auto-par-thread-last*`, `m-auto-par-min-size-get/set` (the state pair dies
  with the gate, named in the edit: its only readers were the gate and auto-explain's
  classification; no src/test caller remains — `m-auto-par-chunk-size` untouched).
  The walk's `->>` arm writes `(auto>> …)` directly; `auto-par>>` dispatch removed
  from expand-by-name, builtin-macro-name?, builtin-macro-form?, and the
  name→expander table (CF-D5 (iii)). Done-bar row 2: `grep -c 'estimate-seed-size'
  vs/src/vs/macros.vs` = **0**. Serving-names sweep: neither
  `vs/toolchain/serving-names.txt` nor `vs/.unresolved-callees` carried any deleted
  name (verified by grep — nothing to remove).
  - **Map-incomplete finding (banked for the finisher):** auto-explain's
    `-explain-meta` called `-gate-fires?` on `(auto-par>> …)` forms — the arm is
    deleted with the shape in the same commit (head falls through to "unknown").
    Tests pinning the deleted shape/gate, for the finisher's pair-3 disposition:
    `l06_c6_auto_explain_test.vs` (pins the gate's explain classification),
    `auto-par-fuse-tree-reduce-test.vs` (comment pins gate expansion),
    `auto-par-thread-last-parallel-test.vs`, `cc_auto_03_test.vs`,
    `auto_macros_test.vs` (use `auto-par>>` — the deleted shape's own tests).
  - Never deleted (per plan): `path-thread`, `transducify-thread`,
    `transducify-auto-par`, the flush-* group machinery (L-ENGINE's target).
  - Editing note: repo AGENTS.md prefers `vs src!` for .vs edits; this lane's edits
    are exact-text replacements (the lane brief's discipline), each verified by a
    whole-file paren/bracket balance scan (net 0, never negative) and by
    preflight-mint (below).
- **HOOK + FWD analyzer side DONE — commit `1ff2956efe0a`, push-verified.**
  HOOK: `f1-thread-last-expand`/`f1-thread-form?` (core `->>` gated by
  `f1-core-head?`); `f1-has?` tests a `->>` form as its expansion; `f1-walk` walks
  a `->>` form's expansion (nil leaves the form for the arrow walk); `f1-site`'s
  reduce chain expands a `->>` source in place. Whole-program hook comment
  retargeted; C-11 order stated at `auto-walk-analyze`.
  FWD: `f6-fwd-note-form!` beside `f1-note-def!` in `auto-walk-eligible?`; per-unit
  edge table in atoms (`f6-fwd-unit`/`f6-fwd-table`/`f6-fwd-verdicts`); discharge
  in `f6-fwd-discharge!` (unit close = an ns/in-ns form or a root form of another
  namespace; also the entry a driver calls for a unit no later form closes — the
  last-unit-of-a-process boundary is named in the report). `VS_F6_FWD`: "0" off /
  "why" prints `F6-FWD <ns>/<name>` / unset on (`f6-fwd-read`, the `f1-on?`
  pattern). Design correction banked: F1's verdicts cannot carry the FWD facts for
  plain data defs (a `(def lines …)` notes "unknown" — its init is no fn literal),
  so the record tracks its own def/defn events and rebind flags.
- **Done-when row 4 ("inverts" clause): NO REFERENT — no edit made, evidence:**
  `vs/test/vs/auto_par_fuse_test.vs` at base is 57 lines, two deftests (T1.1, T1.2),
  neither mentions inversion; `git log --all -S 'inverts' -- vs/test/vs/auto_par_fuse_test.vs`
  is empty (the clause never existed in any ref). If the clause lands later via
  another lane, retirement is a one-clause edit at collation (finisher's).
- **Row 5 test written:** `vs/test/vs/def_elision_world_test.vs` (three namespaces:
  the proved world; a redefined-`lines` world that refuses; a tail ns whose arrival
  discharges the refusal unit inside the same compile). Runtime bars execute on
  pair 3.
- **preflight-mint: 0 findings** (analyzer.vs: 15 new names, 0 deleted;
  macros.vs: 6 deleted, 0 new) against base ef82f0ad.
- NEXT: final report file + declaration. Pair-3 remainders (rows 1, 3, 5's runtime
  bars, the test collisions above) go to the finisher — pair 3 does not exist yet;
  nothing is fabricated against an unlanded pair.

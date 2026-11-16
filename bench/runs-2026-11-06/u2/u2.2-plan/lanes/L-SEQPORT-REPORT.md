# L-SEQPORT — pair-1 report (kind-5 line-view LVp arms, program_runtime.vs)

Lane: L-SEQPORT · branch `claude/vs-1brc-o4c-lseqport` · base: fetched
origin tip of `claude/vs-1brc-o4c` = **9bae89c2ef79** (PLAN bank
5869fd311e49 + STATUS bank; PLAN.md §8 verified present in base).
Pair-2 scope (kind-4 TUP + DOOR, `sst_alloc_t` arity) was NOT touched,
per the dispatch. No foreign commits ever appeared on this branch.

## What landed

**Kind-5 (line-view) arms in `vs/src/vs/kernel/wasm/program_runtime.vs`**
— commit **7b90f7fb41b2**, git diff 121 lines, +115/−6, exactly the
drafted set (draft banked at `L-SEQPORT-DRAFT.md`):

- New defs after `lrp`: `lvp` (view test: struct flag-0 block whose
  call-direct type word = the LineView type word), `lv_line_key` /
  `lv_count_key` (registry hook keys `" vs-line-view-line"` /
  `" vs-line-view-count"`, scat/mklit-encoded), `lv_count` (count hook
  via `vr-find-str` + `pcall1`, native eol-walk fallback over
  (leaf lo hi lim)), `lv_at` (line hook via `pcall2`, native
  `slice_str` line walk fallback), `lv_items` (materialise the line
  vector through lv_count/lv_at).
- Arms: `seqkind` → 5 on lvp · `seqn` → lv_count · `seqat` → lv_at ·
  `eqv_m` native K4p walkers (`lr_eqs`/`lr_eq2` re-read generically over
  fields 0–3; never through seqat, per §8 — an `=` never caches every
  line) · `wide_of` + `coll_hash` native `wide_lr` · `cnt` kind-5 arm
  placed BEFORE the type-byte-26 refusal (views carry type-byte 26 yet
  count natively) · `kcanon` promote → lv_items · `cmp_class` → 6 ·
  `pcompare` element walk via seqn/seqat when either side is kind 5
  (the VEC-only arm at :19341-19352 untouched — pair 2) · `nclass` →
  PersistentVector · `leg_ifnp` lvp → 1.
- LV-10a port-side answers, all NO EDIT by construction: `leg_collp`
  (litkind answers bake/other for struct blocks → collp 1 for a view),
  `hc_kind` (0 by construction), `pitems` (returns the view itself),
  `items_vec` (kind 5 handled generically) — evidence in the draft +
  STATUS.
- Contract compliance: view type word **−254797750**, measured on the
  installed pair via `(vs.core/rt-type-word "vs.core/LineView")` (method
  validated same session: `"vs.core/LineRange"` → 478718277 = U2.1's
  banked constant). L-CORE's landed contract verified firsthand against
  their core.vs (96297310b6b9): qname `vs.core/LineView`, fields
  [leaf lo hi lim] types [4 1 1 1], hooks `" vs-line-view-line"` =
  `(fn [x i] (line-view-nth-d x i (rt-nil)))` and `" vs-line-view-count"`
  = `(fn [x] (line-view-count x))` — matches the port arms exactly.
  `preflight-mint.py` over the edit: **0 findings** (forms 1 · defs 0 ·
  new 0 · arity-changed 0 · deleted 0 for the base→edit preflight of the
  module; the six new defs are additions inside the one edited file —
  no name deleted or renamed, so no serving-names/.unresolved-callees
  change).

**Editing-method disclosure (honest label):** `vs src!` could not read
the 6.3 MB port file today (attempt 1 timeout 600 s, attempt 2 timeout
900 s, batch-feed warm read hit its 2,400 s cap at ~17% CPU share under
fleet load 12–25; the sibling lanes' smaller-file src! calls do
complete). Per L-CORE's banked precedent (they edited core.vs by
exact-text replacement with vs src! down), the edit was applied by
mechanically extracted defs (extents verified against the PLAN ranges),
arm insertions at single-occurrence anchors, per-def paren balance 0,
diffs eyeballed as pure additions. The port gate below is the
parse/emit proof of the result.

## Numbers as printed

- **Port gate: `DSL-PORT program-runtime EMITTED`** — 1,265,298 B ·
  sha256=8bcde0f84d43912a1b50e0ab4c25f7b5d03d97f10a189b0bc13a1c5c1186660a ·
  exports=1256 · declared=802 · generated=CURRENT · `DSL-PORT: 1/1
  emitted` (driver 585 s cold / plan 209 s; windows 88 emitted,
  2,826 of 2,826 defns; stitch 110 s). EMITTED, never IDENTICAL, per
  §4 LV-9(a). First run printed DSL-WAT-REJECTED on a `try_table`
  token — the gate had picked wabt 1.0.36 from ~/.local/bin; with the
  repo's wabt **1.0.39** first on PATH the same emit assembles (the
  emitted WAT contains `func $lvp`, `func $lv_at`, `func $lv_count`,
  `func $lv_items` and 7 `$lvp` call sites).
- **check-import-dag**: program-runtime.wat imports 490 · ↓ 372 ·
  → 20 · host 21 · const 77 · **upward 0 · unresolved 0** (all five
  gate modules emitted). Overall rc=1 comes only from the DOC block:
  docs/import-dag.md is stale AT BASE (runtime.wasm row still lists a
  `sha256` leg; vs1_node.wasm rows describe a module the check itself
  reports gone). My module's measured rows match the doc exactly; the
  `--write-doc` rewrite is not this lane's file.

## What did NOT land — the mint, blocked at base (named owner)

- Serial mint attempt 1: `SERIAL src/vs/kernel/wasm/program_runtime.vs:
  rc 0 · wall 180.4s · E rows 1` → `serial session failed`. The E row:
  `E 1 0 1 0 2689 0 EOF while reading, expected ) (line 87676, col 1)`.
- **Control: the UNEDITED base file fails identically** (same session
  protocol, same shipped-pair builder): E row, form count 2689, at the
  base file's own EOF line 87567. The defect pre-dates this lane.
- Bisect (prefix loads, counts as printed): 60,000 lines → 2,257 ·
  70,000 → 2,417 · 78,000 → 2,545 · 82,000 → 2,625 · 85,000 → 2,657 ·
  87,489 → **2,689** · full → 2,689. Every form before
  `(def leg-names …)` (base line 87,490) completes; the reader dies
  inside leg-names and it never closes.
- leg-names alone (78-line file) loads + compiles clean in the same
  session (`#'user/leg-names`). Variant A (ground-rows/ground-guards
  removed, leg-names ~57 KB earlier) still dies at its last form
  (2,673). Variant B (A + `(def zz-tail 1)` appended) stays at 2,673 —
  the tail form is never reached. Conclusion: the shipped pair's
  session whole-file reader fails on program_runtime.vs at its final
  form after ~2,689 forms / ~6.3 MB, at base and edited alike — a
  cumulative-state reader/session defect; the mechanism (interning vs
  buffer limit) is the owner's to pin. Evidence files:
  `.work/probe-results.txt`, `.work/probe-fine-results.txt`,
  `.work/probe-{solo,nogr,tail}/ses.out`, `.work/mint.log` (worktree).
- **Owner: L-TOOL / the coordinator** (same family as L-CORE's banked
  mint write-phase crashes, already routed to L-TOOL). Until it clears,
  no program_runtime.vs records can be serially minted by ANY lane.
  The parallel mint (pmint2 plan path) was not tried: the dispatch
  prescribed serial; sanctioning the parallel route for this file is
  the coordinator's call.

## What remains, and whose it is

- **Mint of the changed records** (program_runtime.vs only, under
  `vs/records/vs.kernel.wasm.program-runtime/`): blocked as above —
  owner L-TOOL/coordinator; my next action on their go is the serial
  mint exactly as attempted (work dir + verified records copy are
  staged in this worktree's `.work/`), then the diff-harvest +
  `records.py check` per procedure §1 step 5.
- **Pair-1 assembly + the done-when tests on the assembled pair**
  (line_view_test port rows; pins line_range_seq_test, fixed_layout_*,
  struct_deftype_readers_test, deftype_equals_test): the coordinator's
  on-pair step, per the dispatch — honestly labelled as such; nothing
  pair-side was run by this lane.
- **docs/import-dag.md `--write-doc` refresh**: whoever next runs the
  full gate set with doc ownership (the staleness is at base, in rows
  for runtime.wasm / vs1_node.wasm, not this lane's module).

STATUS stream: `L-SEQPORT-STATUS.md` (same directory) carries the full
session log, including the J-disk blocker, the slot claim/release, and
the two-attempt src! diagnosis.

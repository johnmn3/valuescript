# L-CORE REPORT — U2.2 pair 1 (LV + SPL, kind-5 arms only)

Lane: L-CORE · Branch: `claude/vs-1brc-o4c-lcore` · Worktree: `~/workspace/wt/vs-1brc-lcore`
Base: `origin/claude/vs-1brc-o4c` at `5869fd311e49` (the dispatch named `665829386`;
that object does not exist in this clone — recorded in STATUS, not blocking).

## What landed

**LV — the line view (core.vs, beside THE LINE RANGE).** `clojure.string/split-lines`
over a string leaf now answers a LineView: a slab struct of LineRange's genus, own
shape `vs.core/LineView|leaf:4|lo:1|hi:1|lim:1` (four i32/ref fields, LineRange's exact
line rule), allocated as ONE block by the constructor (LV-3's +1-live-block bar).
The constructor holds shape/word/lay ONCE in the one registry var
`" vs-line-view-bundle"` — one `rt-var-find` per build, never LineRange's per-build
re-registration path (LV-0's condition).

**The cache (LV-1/LV-2).** Offsets and line strings live in core under the LZSQ
atom discipline, in a REGISTRY: the one var-registry atom `" vs-line-view-caches"`
holds entry vectors `[leaf lo hi lim coff cstr base rlo rhi rlim]`. Claim/publish
is CAS on the registry atom and on each entry's atoms (core `lazy-cas!`); a loser
drops what it materialised and re-reads the winner's — so a line's string is made
once and `identical?` holds across reads and across walkers. Offsets fill 32
starts at a time from the frontier; a sub-view's entry shares its parent's atoms
and root scan (subvec = a narrower view, no copy). Core's read arms call the core
fns directly, never `rt-seqat`, so core answers do not depend on the port arm's
landing order. Hooks installed at first build for the port: `" vs-line-view?"`,
`" vs-line-view-first"`, `" vs-line-view-lines"`, `" vs-line-view-count"`,
`" vs-line-view-line"`.

**Kind-5 arms (C-4 shared dispatchers, kind 5 only):** vs-count, as-host-array,
vs-first (tb-26), print-seq-items, vs-pr-str (tb-26), -c2-get3, -c2-nth2, -c2-nth3,
coll-nth-total, coll-nth-checked, prog--nth--2, prog--nth--3, prog--peek--1,
prog--pop--1, prog--conj, prog-h-pred-vec?, prog-h-pmap-count, prog-h-lzchunked?
(kind 5 admitted), prog-h-lzitems, prog--rseq--1, prog--vec--1, prog--assoc--3,
prog--update--3/4/5, prog-h-coll-subvec + prog--subvec--2, prog--count--1.
prog--first needed no edit (inherits via vs-first). The corrected peek: a view
answers `line-view-peek` (the LAST line) at prog--peek--1, not the generic
seqkind arm's line 0.

**SPL.** `prog--clojure-string--split-lines` answers `line-view-of`: a STRING_LEAF
of 1..2^31−1 bytes answers the view; anything else (rope, `""`, non-leaf) keeps
`rt-cs-split`'s vector, as `line-range-of` does. `""` still answers `[""]`; a
no-separator leaf's one line is the leaf itself (cs_split's `[s]`).

**Census.** `lineview-census.tsv` amended (+99 rows): the 93 tuple-census sites
carried with kind-5 dispositions, pcompare :19341, leg_collp :24330,
prog--into--3 :7064 / prog-h-editable? :7082 (HEAD numbering), and corrections to
the pfirst row (pfirst :21743 inherits via `cv_first` → core, not seqat) and the
peek row (the census's :6458 is not peek at HEAD; peek is prog--peek--1 :5221).

**Tests.** `test/vs/line_view_test.vs` (the PLAN done-when battery; pair-gated
rows labelled), `wasm-threads/tests/progs/u22_lv_concurrent_nth.vs` + run.py row
`u22-lv-concurrent-nth` (4 workers; marked for the pair/mesh run — a serial
`vs test` cannot carry the concurrency row). The VS_LINEVIEW=force rerun of the
vector deftest set is vacuous for split-lines (0 corpus files call it), so it is
not claimed as proof; line_view_test carries the battery.

## First-step answers (banked in STATUS before coding)

- **TUP-11:** the link aliases bare `nth` to `-c2-nth2` (its own comment);
  `prog--nth--2` is also live. Both armed.
- **LV-10a:** (1) a fresh struct's `rt-struct-set-mut` takes tally_store's
  UNCOUNTED arm (build-time hold, never given back, when no log noted the
  container) — the view's build stores behave exactly as LineRange's; (2)
  prog-h-seq-plain on kind 5 takes the chunked path once lzchunked? admits 5,
  pulling 32 at a time through seqat; (3) prog-h-not-stack answers nil on a
  view; (4) litkind on a FORM frame answers "empty"/"other", never a kind
  (for the record; the view is not a FORM frame).
- **TOOL-3:** `System/getenv` does NOT resolve inside vs.core (session probe:
  "No such namespace: System"). The VS_LINEVIEW reader therefore cannot be the
  `f1-on?` pattern in core; SPL implements the auto (door-gated) behaviour,
  which coincides with force on every input the representation can hold.

## Proof

- Session: all 61 LV/SPL/dispatcher forms compile in THE SESSION over the
  installed pair 61a516ab with core.vs's own declare context mirrored (zero
  resolve/balance errors). The session's answer path is broken in this
  environment — control-proven on a clean session (a fn returning a plain
  string or number traps in the host's answer-load phase) — so behaviour
  numbers come from compiled probes on the minted pair, per the LV-0 precedent.
- Preflight: `preflight-mint.py` over core.vs vs base 5869fd3: 0 findings
  (31 new defs, 0 deleted, 0 arity-changed).
- Mint: serial session over core.vs on the lineage builder (pair 61a516ab):
  2873 forms, **E rows 0**, wall 1869.5 s. Write phase: 2557 units,
  **records changed 140**, diverged 0 (the write's own header and the
  commit's diff agree: 140 `record` files, all in vs.core; an earlier
  draft of this report said 178 — a transcription error, corrected).
  `records.py check` on the minted tree:
  **stale 0 · doubled 0** — against a HEAD baseline of **stale 29 ·
  doubled 0** (definitions 9344, checked on the pristine tree before the
  sync; the 29 are pre-existing on the base branch, and the whole-file
  recompile cleared them; the post-mint tree checks at definitions 9375
  = 9344 + the 31 new line-view defs, on the copy and in place alike).
  Tree diff vs HEAD: +31 def dirs (the line-view family), 0 defs removed.
  Two incidents, both banked in STATUS: mint attempt 1's session was OOM-killed
  at form 529 under box contention; attempt 2's session completed clean but
  the mint driver's write phase crashed with `KeyError: 1` in
  `records.py units_of` against the just-finished dump — the dump read
  afterwards is complete, and the write phase was completed from the banked
  dump (`.work/mint2/serial/core/`) with records.py's own
  cmd_write/cmd_stamps/cmd_check, `VS_RECORDS_MINTER` set from the builder,
  and the pair's logical given as the source path `src/vs/core.vs` (the form
  mint-records itself uses). Flagged for L-TOOL with the traceback.
- Compiled probes on the minted pair: NOT RUN lane-side — a lane does not
  cut/link/land, so no pair carrying the minted records exists in this
  worktree; session behaviour answers are unobtainable in this environment
  (answer path control-broken, above). Behaviour proof rides the
  coordinator's probe pair, per the PLAN's done-when split.
- line_view_test: written and committed (`test/vs/line_view_test.vs`); not run
  lane-side for the same reason. Its pair-gated rows (seq-equality-and-hash,
  partition elements, rseq) are labelled in the file and ride L-SEQPORT's
  port kind-5 arms; the rest ride the coordinator's probe pair.
- SPL split-ms at 500k: NOT MEASURED lane-side — no pair carrying the new
  core exists yet; the ≤1 ms bar is measured on the probe pair by the
  coordinator (PLAN §1 L-CORE). No session number is offered: the session
  image carries the OLD core, so a session timing would measure
  `rt-cs-split`, not the view.

**Known narrow race (accepted for pair 1).** Concurrent FIRST builds in one
process both install the bundle var (plain `rt-var-set!`, no CAS on the var
itself — the same class as LineRange's hook installation): last wins, and
cache entries claimed on the overwritten registry atom in the find/set gap
are orphaned and self-heal on the next read; only string identity for lines
read inside that gap could differ. The claim/publish CAS discipline itself
(LV-2) is unaffected.

## Remainders (named owners)

- **L-SEQPORT (pair 1, its own lane):** the port kind-5 arms (seqkind/seqn/seqat,
  pcompare's walk, kcanon's promotion) — LV's `=`/hash/seq answers and the
  cross-walker identical? proof ride its delivery; the contract (shape, fields,
  hooks, registry entry layout) is published in L-CORE-STATUS.
- **Coordinator to assign:** the VS_LINEVIEW boot-cell reader (boot.vs cell +
  `prog:vs.core/rt-lineview-mode` port export + a 3-line core reader) — only
  needed if force must ever differ from auto on a non-representable input.
- **L-CORE pair 2 (owed, from the census):** the kind-5 pair-test arms in
  prog-h-tr-conj (:13821 family: :13831, :14567) — a 2-line view as a map entry
  for conj/conj!; TUPc and the line-range sst_alloc_t call-site edit (C-5) are
  pair 2 as dispatched.
- **Coordinator / L-TOOL:** `vs src!` is broken in this sandbox (STATUS has the
  diagnosis: RUN-TRIP at vs.src-api/abs-path on any file, fresh compiles only;
  the Nov 5 cached cwasm runs). core.vs was therefore edited with exact-text
  form replacements (per-form + whole-file paren balance verified) and the
  edited texts are the ones the session compiled; when src! is repaired the
  file should be round-tripped through it once to confirm byte equivalence of
  the form stream.

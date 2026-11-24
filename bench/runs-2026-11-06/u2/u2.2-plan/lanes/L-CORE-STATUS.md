# L-CORE STATUS — U2.2 pair 1 (LV + SPL, kind-5 arms only)

Lane: L-CORE · Branch: `claude/vs-1brc-o4c-lcore` · Worktree: `~/workspace/wt/vs-1brc-lcore`

## Base discrepancy (recorded, not blocking)

- Dispatch named base tip `665829386` for `origin/claude/vs-1brc-o4c`. That object does
  NOT exist in this clone (`git rev-parse 665829386` → "Not a valid object name").
- After `git fetch origin`, the fetched `origin/claude/vs-1brc-o4c` tip is
  `5869fd311e49` ("PLAN FINAL (11 lanes, §8 review dispositions…)"), which is also the
  tip checked out in the coordinator's cont worktree. This lane is based on the fetched
  origin tip `5869fd311e49`. Coordinator: please confirm or re-point.

## First-step reads (banked before coding)

### TUP-11 — bare `nth` alias (ANSWERED, static read at HEAD)

core.vs `-c2-nth2` (:3213) carries the comment, verbatim in substance: "a delayed
carrier / cell walks its index: **a linked program's 2-arg `nth` lands HERE (the link
aliases the bare `nth` to this member)**". The census's `prog--nth--2` (:5027) is the
member a program's `prog--nth--2` call / by-value use reaches. So: bare `nth` →
`-c2-nth2`; `prog--nth--2` is also live. Both get kind-5 arms this wave (pair 2 adds
kind 4 in the same forms, per C-4).

### LV-10a — the four reads

1. **tally_store arm for a fresh struct's `rt-struct-set-mut` (LIVE for the struct
   route).** Port `sst_put` (program_runtime.vs:85750) for a ref field (t=4) calls
   `kernel/tally_store s 0 v`. A freshly allocated struct (rt-struct-alloc-t) is
   UNCOUNTED at construction time, so tally_store (tally.vs:1553ff) takes its
   uncounted arm: if no open log noted the container, the widened U4/K6 arm HOLDs
   the stored value (a hold that is never given back) and returns 0; if a log noted
   it, it is published under that log first (hold + drop). The counted arm
   (hold new / drop old) only applies to later stores into an already-counted
   struct. Consequence for LV: the view's leaf and cache atoms stored at build gain
   the build-time hold exactly as LineRange's fields do — no extra LV row needed.
2. **prog-h-seq-plain on kind 5 (core.vs:4722).** Pre-edit: k≠2, `prog-h-lzchunked?`
   false for 5 (kinds 1/3 only), not text → `(rt-seq-from it 5 0)`, a seq view over
   seqat. With this lane's lzchunked? kind-5 arm, it takes the chunked path
   `prog-h-lzixc (rt-lix it) 0 (rt-seqn it 5) "clojure.lang.PersistentVector$ChunkedSeq"`;
   port `lix` (program_runtime.vs:20029) returns any non-kind-2 value as itself, and
   `rt-hof-at` reads through seqat — so the chunked path pulls 32 lines at a time
   through the kind-5 seqat arm once L-SEQPORT's pair-1 lands.
3. **prog-h-not-stack (:5216) on a view (ANSWERED).** A view is not lazy, not a Cons,
   not raw, not a seq view → the fn answers nil (no throw); peek/pop proceed to
   their seqkind arms. No LV edit needed in this form.
4. **litkind on a FORM frame (for the record).** Port `litkind`
   (program_runtime.vs:5915): a FORM block (`is_form_blk`) answers the literal-kind
   string "empty" when its count (@+16) is 0, else "other" — never a collection
   kind. `leg_collp` (:24330) therefore sees "other" for a non-empty FORM frame.
   The line view is a slab struct, not a FORM frame, so this read is not live for
   LV; recorded as charged.

### TOOL-3 — System/getenv inside vs.core (ANSWERED by session probe)

`System/getenv` does NOT resolve inside vs.core: a defn in `(in-ns 'vs.core)`
referencing `(System/getenv k)` fails to compile, "No such namespace: System"
(session E row, pair 61a516ab). Other namespaces use it (analyzer.vs `f1-on?`,
dom.vs, host.vs, eve_disk.vs); vs.core's roster lacks it, and the only port env
export is program-facing `prog:System/getenv/1` (program_runtime.vs:21202), not
a `prog:vs.core/rt-*` export core can declare. So the VS_LINEVIEW reader cannot
be the `f1-on?` pattern in core. Per the U1 precedent the reader is a BOOT CELL
(boot.vs `enc-policy!`-style environ walk writing a cell, e.g. U1_OFF) plus a
port export `prog:vs.core/rt-lineview-mode` — boot.vs and the port are NOT in
L-CORE's file set this wave.
**Adopted this wave:** SPL implements the auto (door-gated) behaviour now. On
every input the representation can hold, force ≡ auto: a rope has no leaf to
view, `""` must answer `[""]`, and a leaf at/past 2^31 bytes has no i32 bounds
— so the door IS the mode distinction for all representable inputs.
**Remainder (named, for the coordinator to assign):** boot.vs cell +
`prog:vs.core/rt-lineview-mode` export + a 3-line core reader, if an operator
ever needs force to differ from auto on a non-representable input.

## Design contract published for L-SEQPORT (LVp pair 1) — SUPERSEDES the fields-4/5 draft above/below in git history

The view is a slab struct of FOUR fields, mirroring LineRange exactly. Shape
signature `vs.core/LineView|leaf:4|lo:1|hi:1|lim:1` (own shape, type-byte 26
genus, per LV-0). Fields by index (rt-struct-get / pg_struct_get):

- 0 `leaf` — the STRING_LEAF (ref)
- 1 `lo`, 2 `hi`, 3 `lim` — i32 byte bounds, exactly LineRange's line rule
  (a line starts at p while p < lim; ends at first \n at/past p before hi, \r
  before that \n excluded; next starts past the \n)

The caches do NOT live in struct fields. A field installed on first read cannot
be published atomically from core (no CAS on a block word in core's roster; two
racers storing different cache atoms would break identical?), and the
constructor may allocate only the one struct block (LV-3). Instead the cache
lives in a REGISTRY: the one var-registry atom `" vs-line-view-caches"` holds a
vector of entries; an entry is the 10-vector
`[leaf lo hi lim coff cstr base rlo rhi rlim]` (leaf/lo/hi/lim = the view's
bounds, the lookup key, leaf by rt-ident?; coff = atom holding the kernel
vector of line-start offsets, filled 32 starts at a time from the frontier
with the root's lim appended as scan-complete sentinel; cstr = atom holding
the kernel vector of cached line strings; base = the view's first line's
index in the root scan; rlo/rhi/rlim = the ROOT range the offsets scan).
Claim/publish is CAS on the registry atom and on the entry's atoms (core
`lazy-cas!`); a loser drops what it materialised and re-reads the winner's
entry/vector/string — so every reader, core or port, reads the ONE cached
string per line and `identical?` holds across walkers. A sub-view's entry
SHARES its parent's coff/cstr atoms and root, with base offset (subvec = a
narrower view over lines [a,b), no copy, per the census disposition).
Port seqat kind 5: use the core hook vars installed at first build —
`" vs-line-view-line"` (fn [view i] → line i or nil past the end),
`" vs-line-view-count"` (fn [view] → n), `" vs-line-view-first"`,
`" vs-line-view-lines"` — or replicate the registry walk; seqn kind 5 = the
count hook (the offsets scan; no strings materialised). Core-side, all LV read
arms use the core fns directly, never rt-seqat, so core answers do not depend
on the port arm's landing order.

## Constructor (LV-0 condition)

Shape/word/lay are held ONCE in the one registry var `" vs-line-view-bundle"`
(a `[shape word lay]` vector), installed on first build together with the
hooks and the caches atom — ONE rt-var-find per build total, never
`line-range-shape`'s per-build path (its shape fn + word/lay finds at
core.vs:16216–16252, the three per-build rt-var-finds LV-0's decision record
attributes the >=34 ms build cost to).

## BLOCKER — `vs src!` does not run in this sandbox (shared; coordinator/L-TOOL)

Every `vs src` / `vs src!` invocation on any file (incl. a 2-line scratch file)
fails with `RUN-TRIP form 3 vs.src-api/abs-path` when run as a freshly compiled
program on the installed pair 61a516ab in this environment (diagnosed
2026-11-07 ~12:31–13:00 ET). Ruled out in order: (1) the sandbox's block of
`cp`'s copy_file_range on repo files — a cat/tar `cp` shim was built and the
trip persisted on a fresh compile; (2) a stale src registry — fresh
VS_SRC_CACHE, same trip; (3) environment — `env -i` clean run, same trip.
Controls: plain `vs -e` programs compile and run fine on the pair; the Nov 5
cached src cwasm DOES run (it reaches core.vs and indexes it). So the defect
is in the CURRENT tree's freshly compiled src program on this pair in this
environment, not in the mechanism. Per the two-attempt rule, diagnosis stopped
there. **Owner: coordinator / L-TOOL (likely all lanes post-restart). My next
action: develop per-form via THE SESSION (ses.sh route, U2.1's method — works,
with core.vs's declare context mirrored in the request file) and retry
`vs src!` after the dev-image remake; the core.vs file edits land via `vs src!`
the moment it runs, or via the session harvest route if the coordinator
directs it.**

## Wave scope reminder (self)

Pair 1 ONLY: LV + SPL + kind-5 arms in the C-4 dispatchers. NOT this wave:
TUPc forms, the line-range sst_alloc_t call-site edit (pair 2, C-5), port forms
(L-SEQPORT's), seqkind/seqn/seqat edits.

## Session proof (2026-11-07, ses.sh over the installed pair 61a516ab)

- All 61 LV/SPL/dispatcher forms (every form in core.vs mentioning line-view)
  COMPILE in THE SESSION with the file's own declare context mirrored
  (`.work/ses8/rows`: zero resolve/balance errors; every install answered clean).
- The session's ANSWER path is broken in this environment, control-proven on a
  clean session with no LV code: a fn returning a plain string or a number
  traps in the host's post-eval answer-load phase (L/Q rows), the E naming the
  callee (`.work/ses10-answers.txt`: `(sesctl)` → E:vs.core/sesctl). The eval
  phase itself is clean. So behaviour answers cannot be read from this session;
  per the LV-0 precedent they are taken from compiled probes on the minted pair
  (post-mint step below). Same family as U2.1's session limits L9/L10.
- Because `vs src!` is down (blocker above), core.vs was edited with exact-text
  form replacements (python; per-form and whole-file paren balance verified,
  file balance 0). The texts are the ones the session compiled.

## Landed in the working tree (this lane, pair 1)

- core.vs: the LV block beside THE LINE RANGE (registry cache design above),
  SPL (`prog--clojure-string--split-lines` answers `line-view-of`), and the
  kind-5 arms: vs-count, as-host-array, vs-first, print-seq-items, vs-pr-str,
  -c2-get3, -c2-nth2, -c2-nth3, coll-nth-total, coll-nth-checked, prog--nth--2,
  prog--nth--3, prog--peek--1 (the corrected peek: line-view-peek, the LAST
  line), prog--pop--1, prog--conj, prog-h-pred-vec?, prog-h-pmap-count,
  prog-h-lzchunked? (kind 5), prog-h-lzitems, prog--rseq--1, prog--vec--1,
  prog--assoc--3, prog--update--3/4/5, prog-h-coll-subvec + prog--subvec--2,
  prog--count--1. prog--first needs no edit (inherits via vs-first).
- test/vs/line_view_test.vs (the PLAN done-when battery; pair-gated rows
  labelled), wasm-threads/tests/progs/u22_lv_concurrent_nth.vs + its run.py
  row `u22-lv-concurrent-nth` (4 workers; marked for the pair/mesh run).

## Mint (2026-11-07) — DONE

- Census amendment, preflight (0 findings), source + tests committed in
  `96297310b6b9` before the mint.
- Attempt 1: serial mint session OOM-killed at form 529 under box contention
  (7.9 GB box, ~2 GB free). Banked; not retried blind.
- Attempt 2 (`.work/mint2/`): the serial session COMPLETED — rc 0, wall
  1869.5 s, **E rows 0** over all 2873 forms (`.work/mint2.log`). The mint
  driver's write phase then crashed: mint-records → pmint2 do_serial2 →
  pmint do_serial → records.py cmd_write → units_of → `KeyError: 1`
  (`starts[rid]`, records.py:494). CORRECTION (from the driver's full log,
  delivered after the salvage): the run's TERMINAL exception was one step
  later — records.py cmd_stamps → stamp_all (records.py:649) →
  FileNotFoundError removing
  `vs.core/prog-h-hier-global/built/vs.core%2fderef@0c74c58fdb8f`, a stamp
  file its own listdir had just returned (a list/remove race in
  stamp_all, the same failure the first manual salvage attempt hit).
  Both crashes are the L-TOOL item; the salvage below stands — it ran
  write/stamps/check in one process over a fresh copy and read clean. Read afterwards, the dump
  (`.work/mint2/serial/core/`: ses.out + p.rec + 2867 module wasms) is
  COMPLETE — its D rows are present and `units_of` succeeds on it (2557
  units). Root cause of the transient read not established; flagged for
  L-TOOL with this traceback. The real records tree was never touched by
  the crashed run (out-root was `.work/records-copy`).
- Salvage (no third session run): the write phase was completed from the
  banked dump with records.py's own cmd_write → cmd_stamps → cmd_check.
  Two self-inflicted wrong turns on the way, both diagnosed from the
  record texts: (a) the pair's logical must be the SOURCE PATH
  (`1=src/vs/core.vs:core.vs`, the form mint-records uses — with
  `vs.core` every record's `source` line and digest changed, minters
  reset, check read stale 2557); (b) `VS_RECORDS_MINTER` must be set
  from the builder sha (mint-records:266) or records land as
  "minter unknown". With both correct: **RECORDS-WRITE: units 2557 ·
  records changed 140 · diverged 0** (toolchain header + commit diff
  agree; 178 in the first write-up of this section was a transcription
  error), and **records.py check:
  stale 0 · doubled 0** on the minted copy. CORRECTION (late-delivered
  baseline run, proc_3e2f00bbb38b): the pristine HEAD tree checks
  **stale 29 · doubled 0** (definitions 9344) — the stale-0 reading
  banked earlier was the post-sync in-place check (definitions 9375),
  misattributed. The 29 are pre-existing on the base branch; the mint
  cleared them. Unchanged defs' records are byte-identical
  (provenance/cutoffs preserved — vs.core/atom diff empty).
- The verified copy was mirrored into `vs/records/` (rsync -a --delete).
  Tree diff vs HEAD: +31 def dirs (the whole line-view family), 0 defs
  removed; the mint commit's diff is 1373 files under vs/records (the
  140 records + their modules/deps/pos + dependent built/ stamp renames).

## Pair-gated from here (not lane-side work)

- Behaviour proof + line_view_test run + SPL split-ms at 500k (≤1 ms bar):
  the coordinator's probe pair over these records (a lane does not
  cut/link/land; the session image carries the old core and its answer
  path is control-broken — see Session proof above).
- L-CORE-REPORT.md is written with these numbers and the named remainders.

NEXT: commit records + STATUS + REPORT, push, verify on FETCH_HEAD; then the lane's pair-1 declaration stands complete pending the coordinator's probe-pair rows.

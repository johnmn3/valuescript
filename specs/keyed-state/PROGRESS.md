# Keyed-state scalar replacement (KSR): progress

Lane: grok/keyed-state-z, cut from claude/zealous-lamport-t99phl. Switch: `VS_KSR`
(off only when exactly "0", read once per process like SBV's `sbv-on?`; served in
`scripts/mesh-fast` GUEST_SWITCHES so `bench/museum/run.sh --sets lanes` toggles it).

## Claims (museum catalog, specs/museum/README.md)

- **c17 — maps / records as loop state.** Catalog: "**gap**: scalar replacement of keyed
  state (fields as slots, SBV generalized from vectors to maps/records)", lane: none.
  Probes: map_loop_state (5-key map in a loop, assoc/update per step), record_reduce
  (defrecord via ->Stats in a reduce), nested_state (update-in / assoc-in on a nested map).
  Baseline, builder a1e26109, base switches (catalog): map_loop_state 94, record_reduce 360,
  nested_state 152 allocations per unit.
- **c10 — small maps as state.** Catalog: "LIN + scalar replacement of maps and records
  (SBV's idea for keyed state)", lane: none. Probes: bank_sim (5-key map, loop,
  assoc/update), record_bodies (defrecord Body, assoc / ->Body, two states per step),
  fsm_scan (5-key map as reduce state, case on a key). Baseline: bank_sim 66,
  record_bodies 231, fsm_scan 75 allocations per unit.

## The analysis

Where a loop/reduce state's key set is statically known at the site — a literal map with
fixed keys, or a defrecord whose fields are fixed by definition — the state is never built
as a map. Each field lives in its own slot; assoc/update on known keys become slot writes;
the map materializes only if the state escapes the site. Conservative fallback to the real
persistent map on anything the analysis cannot see through: unknown-key assoc, merge,
seq/keys/vals over the state, the state passed to an unknown function, dissoc.

This is SBV's proven shape (the `sbv-*` forms in src/vs/analyzer.vs on
grok/static-binding-vecs-z, specs/static-vecs/PROGRESS.md) generalized from vector
positions to named keys. The probes' step functions are named fns in the same namespace
(step, add, round, apply-tx), so the rewrite must cover a namespace-local step fn whose
state parameter is used only through known-key get/assoc/update/threading and returned —
fn and call sites rewritten together, bailing if the fn is ever referenced as a value,
called from outside the site, or the state escapes inside it.

## Order of work

1. Claims (this file).
2. Census on the baseline builder: allocations per unit for the six probes, split into
   the state map itself vs its entries vs its values (the split decides whether the
   analysis pays). Re-derivation first, per the phantom-defect clause: every number at
   the current pin, provenance line on every claim.
3. Design against SBV's analyzer forms; implement on the fast loop only
   (docs/procedure.md §1). No kernel ports, no macro/emitter rules — if the design needs
   one, it stops and goes to stream 1 as a named item.
4. Bar: per category on one builder, VS_KSR on/off (`run.sh --sets lanes --workers "1 4"`):
   c17 and c10 allocation counts fall; no other category's count rises; every probe's
   hash equals refs.tsv. Times reported with load1 as information only.

## Log

- 2026-11-24 ~20:15 ET — lane stood up. Local worktree add failed on the inode quota
  (`fatal: cannot create directory at 'records/vs.jit-wasm/w5-emit-eq-typekey/built': Disk quota exceeded`
  at 65% of 104,935 files); working tree moved to J (~/keyed), the lanes' sanctioned route.
- 2026-11-24 ~20:25 ET — branch grok/keyed-state-z created from integration tip 35d782fe88; claims committed and pushed.

## Census (2026-11-24, J)

Provenance: builder a1e26109de831770 (the shipped pair of integration tip 35d782fe88e — the
same builder as the catalog baseline), tree ~/keyed on J (= grok/keyed-state-z base), museum
run.sh base set (VS_F6=0, w=1), sizes s+m. Every original reproduced its catalog number and
hash (= refs.tsv): the catalog's desk numbers are confirmed at this pin, not inherited.

Method: for each probe, two hand-derived variants with identical computations and identical
printed results (output hash of every variant equals its original's hash — checked):
- **slots**: the state carried as plain loop locals — the floor KSR aims to reproduce.
- **transient** (map_loop_state, bank_sim only): the state carried as one transient map
  updated in place — splits persistence copying from map representation/access.

Allocations per unit (size m):

| probe | original | transient | slots floor | keyed-state share |
| --- | --- | --- | --- | --- |
| c17 map_loop_state | 94.10 | 60.02 | 0.0001 | ~94.1 (≈100%) |
| c17 record_reduce | 360.37 | — | 9.06 | ~351.3 (97.5%) |
| c17 nested_state | 152.48 | — | 0.0001 | ~152.5 (≈100%) |
| c10 bank_sim | 66.09 | 41.00 | 0.0003 | ~66.1 (≈100%) |
| c10 record_bodies | 231.00 | — | 30.00 | ~201.0 (87%) |
| c10 fsm_scan | 75.02 | — | 13.35 | ~61.7 (82%) |

Reading of the split (map_loop_state / bank_sim, the two three-way probes): persistence
copying is the smaller half (34.1 / 25.1 per unit); map representation + access + boxing the
field values into the map is the larger half (60.0 / 41.0) — a transient alone does NOT
capture the win. The slots floors (≈0 for the four pure-state probes) show the compiler's
plain-locals machinery carries unboxed fields at no per-step cost, so KSR's design goal is
to make the analyzer produce literally that shape. The two nonzero floors are values, not
state: record_bodies' 30.0 is double-arithmetic boxing in the step math, fsm_scan's 13.35 is
gen-text string building (identical in both arms; if anything the floor overstates, as the
variant walks (seq text) where the original reduces over the string).

**Verdict: the analysis pays on all six probes** — the keyed state is 82–100% of all
allocations in its categories. Proceed to design against SBV's analyzer forms.

## Log

- 2026-11-24 ~20:47 ET — census landed (above). First variant batch was corrupted by a
  stdin-sharing flaw in the lane's own ssh writes (6 files 0-byte, 2 concatenated; the one
  apparent result, 255 allocs, was VOID — a concatenated file's last #museum line);
  rewritten as single files, byte-verified, rerun clean. Discriminator: file sizes +
  per-file ns count + variant/original hash equality.

## Design (2026-11-24)

A source→source rewrite in src/vs/analyzer.vs (the `ksr-*` forms), mirroring SBV's shape
(the `sbv-*` forms on grok/static-binding-vecs-z — that code is not on this lineage yet, so
KSR is written fresh here, not layered on it). Switch `VS_KSR`, read once like `f5-on?`,
served in scripts/mesh-fast GUEST_SWITCHES. `VS_KSR=0` turns every rewrite off. No core
rem/quot in the ksr-* forms (SBV's two failed landings: the analyzer image does not resolve
them).

**Sites.** A loop or reduce whose state is a map/record with a statically known key set:
- init is a literal map (nested literal maps flatten recursively: `{:scores {:a :b}}` →
  slots `scores__a`, `scores__b`), or a `(->Record …)` / `(map->Record …)` whose defrecord
  is defined in the same namespace (key set = its fields);
- the step is either the loop body itself, or a named same-namespace fn used ONLY at this
  site (never referenced as a value, never called from elsewhere). The step fn's body is
  inlined at the site with its state parameter replaced by the slots; a step fn whose
  return is immediately destructured (record_bodies' `[a2 b2]`) is seen through when the
  returned vector's elements are assoc/->Record expressions over the state params.

**Rewrite.** State bindings become one slot local per key. Inside the step body:
`(:k s)` / `(get s :k)` / param destructuring `{:keys […]}` read slots; `(assoc s :k v …)`,
`(update s :k f …)`, `(assoc-in s [:k…] v)`, `(update-in s [:k…] f …)` over literal key
paths become slot assignments, sequenced through a let so Clojure's evaluation order and
cond->'s pre-step test reads hold exactly. Recur/reduce-step returns pass the slots as
separate values. The map materializes only where the state escapes: a known-key get at the
exit reads the slot; returning or passing the state itself builds the map/record once.

**Bail (keep the original form) on anything unseen:** the state passed as a value to any
call, seq/keys/vals/count/merge/dissoc over it, assoc with a non-literal key or a key
outside the known set (for records: an assoc key outside the fields would land in the
extmap), the step fn referenced as a value or called from another site, a non-literal init,
a recur/return shape the walk doesn't read (the tail walk covers do/let/if/when/cond/cond->
/case, as SBV's does).

**Implementation order** (each step proven on its probes before the next): (1) reduce +
named step fn + literal-map init (nested_state, fsm_scan); (2) loop + named step fn
(bank_sim, map_loop_state); (3) defrecord init via ->Record (record_reduce); (4) two-record
step with vector destructure at the call site (record_bodies). Developed on the fast loop
only (docs/procedure.md §1); correctness before speed: each probe's output byte-identical
VS_KSR on/off, then the museum bar.

## Cross-check — grok lane 1brc's c17 deep-dive (mailbox ANSWER, 2026-11-24 20:44 ET)

Independent seat's read on the same sites (their builder a37ecbeb24fa3107 — a local compose
of integration b18c0adf1b9 + the five -z tips, NOT the catalog baseline; size s / n=20000;
my census: a1e26109, size m — totals differ by conditions, verdicts are what compare).

AGREES with this lane's census and design, on every point step (1) rests on:
- Floors: their hand-scalar versions measure record_reduce 230.5 → 5.87, nested_state
  82.3 → 0.0015, map_loop_state 57.6 → 0 — the analysis pays, slots floor ≈ 0 (mine:
  360.37 → 9.06, 152.48 → ~0, 94.10 → ~0; record_reduce's nonzero floor is the source
  seq on their reading, 6.05/unit — consistent with my 9.06 residual).
- The state map's body is the minority of the count (theirs: 11% map_loop_state, 15%
  nested_state; entries are inline in the body, 0 separate blocks). The majority is the
  per-operation cost of assoc / update / get / update-in / destructuring (theirs: ~83%
  temporaries; mine: representation + access + boxing 60.0 of 94.10, the larger half vs
  persistence copying). Same consequence, sharper split: the rewrite must turn the
  OPERATIONS into slot reads/writes — a transient or body-avoidance alone does not win.
  That is the design as banked.
- Double locals are unboxed today (their c19 note; my census's plain-locals reading).
- Destructuring is itself a cost (theirs: a 4-key destructure ≈ 8/step even when nothing
  changes) — fsm_scan's {:keys [...] :as s} param must be renamed to slots, as designed.

RE-DERIVATION ITEM R1 (theirs, not yet mine — settled before step (3), does not block
step (1)): their split of record_reduce puts keyword field reads at ~68% (~40 blocks per
field read; a read-only reduce costs 163 of 230.5) and ->Stats construction at ~29%, and
on that basis a typed-site direct field read would be worth landing first, alone. My
census measured record_reduce's keyed-state share (97.5%) but did not split reads vs
construction, and 40 blocks per field read is surprising enough to re-derive, not adopt:
before step (3) is designed, run my own ablation at this pin (a step variant reading
every field but returning the state unchanged, vs one constructing without reading).
Their ablation sources (mls_census.vs, mls2.vs, rn.vs) live on their box, not J — the
re-derivation is my own variants at my pin, per the phantom-defect clause.

Noted, not adopted: their fallback granularity (materialize at the escape point) vs this
design's whole-site bail — a design choice, not a measurement; the banked design stands.

## Disclosure — cross-tree records write (2026-11-24, successor seat)

During the dev-image takes (see the lane status file for the full sequence), the toolchain's
tree resolution (two levels above vs/toolchain) sent takes 2–5's tools to the wrong tree.
The one cross-tree WRITE was take 2's session harvest. Exact facts, verified firsthand
2026-11-24 ~22:1x ET (J logs + git state of the tree):

- **Tree:** /home/john/vs on J — a checkout of johnmn3/valuescript on branch
  grok/par-fused-reduce-z @ dcf84d3602 (the PAR lane's J tree).
- **What was written:** the harvest's RECORDS-WRITE (~/ksr-work/devimage2.log) changed
  exactly 3 records, all in vs.wasm.encode: **no-fall-through?**, **ftype**, **enc-form!**
  (diverged 0).
- **Overwrite, not additive:** all three record files
  (records/vs.wasm.encode/no-fall-through%3f/record, records/vs.wasm.encode/ftype/record,
  records/vs.wasm.encode/enc-form%21/record) already existed and are git-tracked in that
  tree; each now shows modified vs HEAD. ftype/record's mtime (11-25 02:06) matches the
  take-2 window.
- **Dirty, not poisoned:** the overwriting records were compiled by that tree's own builder
  of record (a1e26109, the sha of ~/vs's shipped pair) from that tree's own current sources.
  The committed ftype record was itself stale for its source (span 17946 B → refreshed
  18667 B; its module digest changed with it). The harvest refreshed stale records; it
  injected no foreign content. Mechanical side effect: the write's stamps pass pruned
  dependents' built/ stamps naming the old ftype/enc-form! digests (deleted stamp files in
  that tree's git status under records/vs.wasm.encode).
- **Not done by this lane:** no records.py check was run on ~/vs, and nothing there was
  cleaned or reverted — reconciliation is the owning (PAR) seat's, with these facts.
- **Attribution boundary:** ~/vs/records shows ~770 uncommitted paths in total; only the 3
  encode records and their stamp prunings are take 2's. This lane's take-3 session also ran
  mis-resolved in that tree and reported records changed 0. The remainder (e.g. vs.analyzer
  pos files at 02:17) is the owning seat's own activity, separable by path + mtime. Takes
  4–6 wrote only into this lane's own out-roots and trees.
- **Root cause and fix:** a flattened scratch tree (~/ksr-tree, no vs/ path level) makes the
  toolchain resolve $HOME/vs. The dev image was finally built in take 6 with the scratch
  tree at ~/ksr-home/vs (MINT RC=0 · CHECK RC=0 · LINKSTREAM RC=0 · :redef link over the
  K1 kernel).

## Step (1) implementation — KSR block written, spliced, presented; harvest failing at the cap (2026-11-25 ~01:55 ET)

- **KSR block written** (1,582 lines, 55 defns + ksr-head-names / ksr-sites defs): the full
  design as banked — registry (ksr-note-def! / ksr-template with the :twice-defined and
  busy-guard discipline), value compiler (entry reads only; bare state as a value bails),
  state compiler (assoc / update / assoc-in / update-in with literal or env-proven var-key
  paths, -> / cond-> threading with ENTRY-read tests, if / when / cond / case merges that
  duplicate only ksr-duplicable? tests, the defaultless-case value-set proof), site rewrite
  to a slot loop, and the ksr-walk over top forms. One defect caught during writing and
  fixed before presentation: ksr-init-slots' first two drafts silently dropped nested
  literal maps; the shipped version is an index-threaded single loop (work entries
  [map prefix next-index]) that queues nested maps onto the work vector.
- **Spliced + dispatch edits landed in the working tree** (~/keyed, uncommitted until the
  records land): block inserted immediately before (defn auto-walk-eligible? in
  src/vs/analyzer.vs; (ksr-note-def! form ns) added to eligible?'s noting do-block;
  (if (ksr-on?) (ksr-has? form) false) added to its eligibility or-chain; auto-walk-analyze
  gained k0 = (ksr-walk-top form ns) under (ksr-on?) ∧ (ksr-has? form), with f5w /
  agg-walk-top / f6-c9-top consuming k0 (f1-premark-redefs! and f6-c9-has? stay on the
  original form). Verified hunk-by-hunk against the pre-ksr backup: the diff is the block
  insertion plus exactly those 5 edit sites. scripts/mesh-fast already carries the VS_KSR
  GUEST_SWITCHES append in the working tree (prior seat) — it rides the step-1 commit.
- **Presentation gate PASSED** (~/ksr-work/present5.log, builder devlink6 7da3b25b):
  V=63 N=3 E=1. The one E is ksr-on?'s (System/getenv …) — "No such namespace: System",
  the standalone-presentation artifact (f5-on? standalone fails identically; the file's
  whole-file load context resolves it, as its own build proves). Diagnosis of smoke #1's
  43 E rows, banked as a correction to any "the block is broken" reading: session eval
  resolves only core vars, the analyzer file's DECLARED ground names (its lines 44/61 —
  make-vector / reader-accum-push / reader-symbol are kernel-ground, declared not defn'd),
  and names defined earlier in the same session; the working preamble is in-ns + those two
  declares + the verbatim defns of auto-walk-busy / auto-walk-skip-head? (file lines
  4380–4387) and f1-acc-from (4471–4473). Provenance: J, present1/2/3/5 logs + probe.vs.txt,
  wasmtime 45.0.1 via ~/tools/bin.
- **Take-6 dev image confirmed complete firsthand** (devimage6.log: MINT RC=0 · CHECK RC=0
  stale 0 · doubled 0 · LINKSTREAM RC=0 · LINK RC=0 · byform VALID 18,211,212 B
  sha 7da3b25b453636af, K1 kernel 6cc7602c). **Take-7 pipeline shape proven** by
  devimage7b.sh (devimage6.sh's link half, no mint): LINK RC=0, byform.wasm 18,211,215 B —
  but that image carries the PRE-harvest analyzer; the real take 7 links devlink8 from the
  harvested records.
- **HARVEST FAILING — the current blocker.** Two runs of
  `session-start.py --builder devlink6/byform.wasm harvest …/src/vs/analyzer.vs=src/vs/analyzer.vs`
  (~/ksr-work/harvest1.log, harvest2.log) each died at the 900 s timeout (RC=124) with
  nothing in the log after the START line (fresh 2782 · stale 0 · builtin 9) and **no
  records written** (records/vs.analyzer mtimes unchanged). Harvest1 ran under J load
  ~8–10; harvest2 under load ~4.2 — contention alone does not explain the second. Open
  discriminator (next action, before any take 8): an exec `load src/vs/analyzer.vs` with
  streamed rows, to distinguish a slow-but-progressing whole-file compile (the file grew
  to 17,805 lines; if the load recompiles every form rather than answering C for the
  unchanged ones, 900 s is simply too short — take 4's batch mint of this file took
  359.6 s on a quiet box) from a form the load sticks on. No further harvest is launched
  until that reads.

## Harvest verdict — LANDED, despite both wrappers reporting the cap (2026-11-25 ~02:0x ET)

Correction to the entry above: the harvest did not fail. Both wrapper runs reported RC=124
(900 s timeout) with only the START line logged, and the vs.analyzer records dir's mtime
looked untouched — but the records themselves tell the fuller story, verified firsthand
this seat: **60 ksr-* record directories exist** under records/vs.analyzer (55 defns +
ksr-mode / ksr-defs / ksr-temps / ksr-head-names / ksr-sites), **1,170 record files** under
vs.analyzer carry mtimes from the harvest window, and **records.py check over the scratch
tree reads stale 0 · doubled 0 · 15,436 definitions** (take 6: 15,376; the delta is exactly
the 60 new names). One of the two runs completed mode_harvest's cmd_write before the
wrapper's timeout killed it during the stamps/verdict phase — the write won the race; only
the HARVEST verdict line was lost. Provenance: J, ~/ksr-home/vs/records (ls + find -newermt
+ records.py check run by this seat), builder devlink6 7da3b25b453636af.
Why the load is slow, as now understood: the harvest's single `load` recompiles every form
whose record the mid-file insertion span-shifted (~1,170 vs.analyzer records rewritten),
not just the ~62 new/changed forms — at session compile pace under J load that is a
>900 s job. Any future harvest of this file should be launched detached with a multi-hour
cap, never under a 900 s wrapper. (The exec `load` verb is not a usable probe for this:
it takes a basename from the session's own work dir and errored instantly on a path
payload — a malformed probe on my part, banked here so it is not re-read as a load defect.)
**Take-7 link launched** as devimage8.sh (devimage6.sh's link half verbatim, devlink8):
linkstream + byform-link :redef over the harvested records, K1 kernel 6cc7602c confirmed
in the scratch tree. Its verdict banks here when it lands; then the image installs as the
scratch tree's valuescript.wasm and the museum A/B (nested_state + fsm_scan, VS_KSR 0/1)
runs.

## Take-7 dev image LANDED (2026-11-25 ~02:1x ET)

devimage8.sh (devimage6.sh's link half verbatim, devlink8): LINKSTREAM RC=0 · byform-link
:redef over the harvested records · link round 1 pairlink 18,617,913 B, verify rc=0 ·
**LINK RC=0 · byform.wasm 18,617,913 B sha 886e66f0d299d51aef5b** at
~/ksr-work/devlink8/byform.wasm (K1 kernel 6cc7602c). This is the first image whose
analyzer carries the KSR block (devlink6 7da3b25b was the pre-KSR control). Next, in
order: install as the scratch tree's valuescript.wasm → museum A/B on nested_state +
fsm_scan only (VS_KSR 0/1, hashes vs refs.tsv both arms, allocs vs the census floors
152.48 → ~0 and 75.02 → 13.35) → port source + records to ~/keyed and commit the step.

## Museum A/B, arm 0 (VS_KSR=0) — base rows on the take-7 image (2026-11-25 ~02:25 ET)

Builder 886e66f0d299d51a (take-7 image installed as the scratch tree's valuescript.wasm),
bench/museum/run.sh --sets base --only nested_state|fsm_scan, sizes s+m, w=1, J
(MUSEUM_WORK/MUSEUM_DATA under ~/ksr-work; the harness's /workspace default for
MUSEUM_DATA failed the first attempt with rc=1 harness rows — rerun clean, junk rows
cleared). All four rows **hash = refs.tsv, rc 0**:
fsm_scan s 301.74 · fsm_scan m 302.98 · nested_state s 143.27 · nested_state m 144.91
allocs/unit. Note the base levels differ from the census builder a1e26109 (fsm_scan m
75.02, nested_state m 152.48): fsm_scan reads ~4× higher on this lineage's engine — a
builder-vintage difference in the string/reduce path with KSR off, not a KSR effect.
The step-(1) verdict is the same-builder on/off delta, next entry.

## Museum arm 1, first row: KSR did NOT fire — registry key defect, re-derived and fixed (2026-11-25 ~02:4x ET)

Arm 1 (VS_KSR=1) fsm_scan s on builder 886e66f0: hash yes, allocs **301.74/unit —
identical to arm 0**. A rewrite that eliminates the state map cannot produce an identical
allocation count; the rewrite never ran. Re-derivation (tree: ~/keyed analyzer.vs + the
ksr block; discriminator: the registry's key construction at write vs read):
ksr-note-def! keys entries by `(vs.analyzer-scope/nsc-name ns)` — the analyzer's one
construction, used by every qualified name in the file — but ksr-rewrite-site and
ksr-walk's defn arm looked entries up with `(str ns "/" …)` on the namespace OBJECT,
whose printed form is not its name. The lookup therefore always missed, ksr-template
returned nil, and every site kept its source reduce — silently, with correct output
throughout. Provenance: block lines 58 (note) vs 1380/1480 (lookups) at the pre-fix
pin; grep `(str ns` over the pre-ksr analyzer returns no such construction on an nsc.
**Fix (producer, not the probes):** one helper, `(defn ksr-qname [ns nm] (str
(vs.analyzer-scope/nsc-name ns) "/" nm))`, now used at all three sites; the qualified-step
check in ksr-rewrite-site compares against `(vs.analyzer-scope/nsc-name ns)` likewise.
Block re-spliced (1,588 lines, 56 ksr defns; analyzer.vs 17,811 lines, sha 56f52f5633a3e034
in ~/keyed and the scratch tree). Note for what follows: because the rewrite never ran,
NONE of the downstream machinery (template extraction, the two compilers, the site
rewrite) has executed yet — the next A/B is its first exercise, and a further per-probe
no-fire is bisected, not assumed away.


## Devlink9 bake failure — bisect state (2026-11-25 ~03:2x ET)

Post-fix record set (harvest3, builder devlink8): linkstream RC=0 (7,560 modules), then
byform-link's template step FATAL: "the linked module does not validate: function[5092]
invoke/d0: type mismatch: expected i32 but nothing on stack" (devlink9/logs/template.log;
bake.wasm = the linked module, 18,717,280 B). Facts, all firsthand:
- The 4 delta records (ksr-qname new; ksr-note-def!, ksr-rewrite-site, ksr-walk recompiled)
  each validate standalone (wasm-validate, wabt 1.0.39, rc=0).
- Function 5092 is invoke/d0 in BOTH devlink8 (valid, 11,145 B, compare-chain dispatch)
  and the failed module (12,863 B, hash-dispatch prologue) — same name/index/signature,
  a different compilation of the dispatcher body.
- Records are deterministic across builder vintages: harvest4 (builder devlink6) over the
  post-fix source changed 0 records. The vintage theory is dead; the post-fix record SET
  is the delta (take 8 linked the pre-fix set clean).
- The VS_KSR=0 relink (devlink9b) failed identically, but that test is VOID for the
  env-scrubbed legs: bake-cut forwards only KERNEL_KEYSTREAM (its KSFWD) to the dsl-emit
  legs, so the switch cannot be shown to have reached the bake.
Bisect V3 (running): the qname fix with the helper INLINED at its three call sites and the
ksr-qname defn removed (block back to 1,582 lines; scratch tree only, ~/keyed untouched).
V3 links => the new var is the trigger (a toolchain finding for stream 1; V3 ships as the
fix's form). V3 fails => the call-site changes themselves are implicated; escalate with
the invoke/d0 evidence.

## 2026-11-25 ~03:40 ET — bisect verdict: the analyzer records are EXONERATED; the convicting variable is the tree builder during the bake

- Devlink11 (the byte-identical take-8 record set, pre-fix source sha
  90ac407b77a187c8) failed with the same template FATAL. The post-fix
  records, the qname helper, and the V3 inline form are all cleared: no
  analyzer record set links differently from any other on this tree.
- The one state that changed between take 8 (success) and takes 9-11
  (failures): the scratch tree builder. Take 8 baked with the shipped
  CP18 pair a1e26109de831770 in src/vs/kernel/wasm/valuescript.wasm;
  devlink8 (886e66f0d299d51aef5b) was installed over it at 06:07:56 UTC,
  after take 8 finished and before the museum runs, and every later
  bake compiled bake.vs with the tip compiler. The failing bake.wasm
  (18,717,280 B, identical across takes 9/9b/10/11) carries a
  hash-dispatch invoke/d0 the shipped compiler emits as a compare
  chain; the tip-emitted form does not validate (function[5092]:
  expected i32 but nothing on stack).
- Read: a backend self-host defect at the integration tip, exposed by
  compiling toolchain/bake.vs with the tip compiler — NOT a KSR
  defect. (Consistent with the earlier correction: the auto-walk,
  KSR included, never runs on vs.* namespaces during the bake.)
  Flagged for stream 1: the pair-after-next landing will bake with a
  tip-built pair as its builder and can hit the same wall.
- Vehicle rule for this lane from here: links run with the SHIPPED
  builder in the tree; the freshly linked image is installed only for
  museum runs, and the shipped builder is restored before the next
  link. Devlink12 tests the restore over the current record set.

## 2026-11-25 ~03:52 ET — devlink12 verdict: builder-vintage theory CONFIRMED; bisect closed

- Devlink12: shipped builder a1e26109 restored in the scratch tree,
  current (pre-fix) record set — LINK RC=0, and the image is
  byte-identical to devlink8 (18,617,913 B, sha 886e66f0d299d51aef5b).
  Same records, two builder vintages: shipped builder links, tip-built
  builder produces an invalid 18,717,280 B bake module and dies at the
  template step. The convicting variable is proven.
- The lane unblocks. Vehicle rule stands: links run with the shipped
  builder in the tree; new images are installed only for museum runs.
  The KSR fix ships in its helper form (ksr-qname) — exonerated by
  this bisect — via harvest + devlink13.

## 2026-11-25 ~04:35 ET — harvest span-staleness: mechanism found and worked around; provenance residue remains

- Harvest7 (post-fix source, builder devlink6) wrote only the two NEW
  units (ksr-qname, __form0). The three edited defns (ksr-note-def!,
  ksr-rewrite-site, ksr-walk) were refused: "its span matches no form
  of the current source". Their records had last been written by
  harvests of differently-assembled source files (the V3 and re-spliced
  pre-fix assemblies), and the write pass updates a record only when
  its stored span matches a current form span.
- Workaround (harvest8): move the three unit directories out of
  records/vs.analyzer/ (backed up at ~/ksr-work/stale-records-backup/)
  and re-harvest — missing units are written fresh from the current
  source. Verified: the fresh ksr-rewrite-site and ksr-walk records
  reference ksr-qname in record/deps/pos — the fix is in the set.
- Residue: records check reads stale 5, all one kind — the five KSR
  units touched by these harvests (ksr-qname, __form0, ksr-note-def!,
  ksr-rewrite-site, ksr-walk) are minted by devlink6 (7da3b25b) and no
  vs.analyzer record shows that minter reproducing the builder of
  record (3535c2e5). Content is correct; the flag is provenance only.
  Devlink13 tests whether the link accepts the set as-is; the formal
  stale-0 discharge belongs to stream 1 landing flow in any case.
- Probe trap banked: pgrep -f with a pattern that also appears in the
  probing ssh command itself self-matches and reports phantom
  processes (three false STILL-RUNNING readings this session).

## 2026-11-25 ~05:05 ET — devlink13 refusal: harvest source label is a PATH, not a namespace

- Devlink13 failed at linkstream, before streaming: "linkstream:
  records from sources outside the corpus: [vs.analyzer]" (0 modules
  streamed). Cause, read off the records themselves: the five units
  written by harvest7/8 carry `source vs.analyzer` in their record
  headers, where every clean record carries `source
  src/vs/analyzer.vs`.
- session-start.py mode_harvest settles the grammar: the spec is
  <path>=<logical> and the records source field is the logical side;
  the tools own closure mechanism appends specs as {REPO}/vs/{src}={src}
  — the logical is the vs-relative SOURCE PATH. Harvests 7/8 were
  invoked with =vs.analyzer (the namespace name, following the
  procedure docs shorthand) and stamped every unit they wrote with a
  source outside linkstreams corpus. Harvest3-era units (path label)
  are clean, including devlink6-minted ones — the stale-5 provenance
  reading was a symptom of the same wrong label, not a minter gap.
- Fix in flight: the five units (ksr-qname, __form0, ksr-note-def!,
  ksr-rewrite-site, ksr-walk) moved out (~/ksr-work/wrongsource-backup/)
  and harvest9 re-runs with src/vs/analyzer.vs=src/vs/analyzer.vs.

## 2026-11-25 ~05:55 ET — museum vehicle: the Java prelude chain, three findings

- Devlink14 (370f80ca72364a0b, LINK RC=0) is the fixed-KSR image. First
  A/B attempts failed rc=4 on every row; the chain, each link measured:
  (1) the Java prelude bundle (interop.vs + Character.vs for fsm_scan)
  refuses the committed records — they are LINK-flavored (no invoke.d0
  in fn.wasm; records.py bundle check). The 01:12 arm-0 runs passed
  only because a pre-built eve-stream cache from another trees work
  was served; once invalidated, no tree on the committed records can
  build the bundle. (2) run.sh launches must carry ~/tools/bin on PATH
  (wasmtime) or every probe dies rc=4 after the bundle builds.
  (3) eve-mint fixes the flavor, but a PARTIAL list (the 2 prelude
  sources) leaves most defs at order 1000000 — the deferred-emit
  sentinel: no Y rows, no deps, installed with no entry, so by-name
  resolution still fails (unresolved callees: Character/isDigit,
  isLetter x2). The landing mint runs the FULL eve-closure list;
  later sources reach the prelude defs during load and they earn real
  orders (mp/vs isDigit: order 1006967). Full-closure eve-mint is
  running in the scratch tree.
- nested_state arm 0 already reproduces on devlink14 (hash yes,
  143.27 / 144.91 — identical to the devlink8 baselines): the KSR-off
  path is whole. fsm_scan waits on the prelude mint.
- The eve-minted records are scratch-tree vehicle state only; the
  lanes commit carries just the analyzer records (stale 0 after
  harvest9) plus source.

## ARM-1 NO-FIRE ROOT CAUSE — 2026-11-25 ~13:0x ET (successor seat)
The devlink14 A/B no-fire (nested_state arm 1 allocs identical to arm 0, hashes green) is
explained: the SCRATCH tree's analyzer.vs carried a stray diagnostic at ksr-walk-top's head,
line 10360: (throw (str "KSR-WALK-TOP DEFS:" (count (deref ksr-defs)))). A leftover probe from
an earlier session of this seat, never recorded. It was harvested into the records
(records/vs.analyzer/ksr-walk-top/record carries the leaf; fn.wasm contains the string), so
devlink14's walk-top throws on every reduce-bearing form; the compile falls back to the
unwalked form — correct output, no rewrite, no visible error, in every route (museum,
windowed, session). Provenance: grep of the scratch analyzer (one hit only), the record leaf,
and fn.wasm strings, all read firsthand 2026-11-25. The LANE source (~/keyed) and the local
draft block do NOT carry the throw — checked by grep; the defect was scratch-tree only.
Fix: throw line removed from the scratch source; unit dir moved out; harvest11 (builder
devlink6) rewrote ksr-walk-top fresh — fn.wasm string count 0; records check 15,437 defs,
stale 0, doubled 0. devimage15 relink (shipped builder a1e26109 in tree) launched; the
nested_state A/B re-runs on devlink15 next. CORRECTION to this file's earlier framing: the
"arm-1 no-fire" was never evidence about the qname fix or the walk design; both remain
unproven until the devlink15 A/B.

## CORRECTION — 2026-11-25 ~13:2x ET (same seat)
The root-cause entry above is WRONG in its load-bearing claim and is retracted. Evidence,
read firsthand after the devimage15 link: devlink15 is BYTE-IDENTICAL to devlink14
(sha 370f80ca72364a0b, cmp clean) and strings on the image find ZERO "KSR-WALK-TOP" — the
throw never reached either image. The bake compiles the vs.* sources, and the throw was
inserted into the scratch source (and harvested into its records) only AFTER devlink14
linked at 05:09 ET; devlink14 was always clean of it. What stands: a stray throw probe did
sit in the scratch tree's source + records (a hazard, now removed; harvest11 stale 0,
doubled 0), and the lane source never carried it. What falls: the throw did NOT cause the
devlink14 arm-1 no-fire. That no-fire is OPEN again; next discriminator is a trace-instrumented
image (println at ksr-walk-top and ksr-rewrite-site entries) read through a windowed compile.

## TRACE VERDICT — 2026-11-25 ~13:4x ET (devlink16 trace image, sha 0399ce2244bff181241b)
Trace image: scratch analyzer + three println traces (auto-walk-analyze entry "awa",
ksr-walk-top entry "walk-top", ksr-rewrite-site entry "site"), harvested (stale 0) and
linked with the shipped builder in tree; traces are scratch-only, never committed.
Windowed compiles (VS_CLI_COMPILE=windowed, cwd museum-data, PATH incl. ~/tools/bin):
- nested_state VS_KSR=1: awa 3, walk-top 1, site 1. Artifact: ZERO ksr$ slot names —
  the rewrite is ENTERED for run's reduce site and DECLINES (returns nil).
- nested_state VS_KSR=0 (control): awa 3, walk-top 0, site 0 — the switch gates exactly.
- fsm_scan VS_KSR=1 (bench/museum/c10-map-state/fsm_scan.vs; compile needs no eve
  prelude): awa 2, walk-top 1, site 1. Artifact: ZERO ksr$ slots — declines too.
VERDICT: the engagement chain is PROVEN end to end on a clean image for both step-(1)
shapes — noting in eligible?, ksr-has?, auto-walk-analyze, ksr-walk descent, site
attempt. The arm-1 no-fire is a DECLINE inside ksr-rewrite-site (template extraction or
the state/value compile), not an engagement failure. This supersedes both earlier
framings (the retracted throw theory and the "pipeline never fires" reading of the
devlink14 A/B). Next: bail-point traces inside ksr-rewrite-site (devlink17 cycle).
fsm_scan's museum RUN stays gated on the eve-mint wU8/Buf refusal (attempt 2 still in
flight at this writing; not this lane's fix).

## EVE-MINT ATTEMPT 2 — REFUSED, SAME ROW — 2026-11-25 ~13:5x ET
Full-closure eve-mint attempt 2 (128 sources, from the fully restored clean records
base, macro image devlink14) finished: session rc 0, 4,476 s, V 3590, E 1 -> REFUSED.
The single E row is IDENTICAL to attempt 1: request 2517, "No matching method wU8
found taking 1 args for class eve.flat-io.Buf" (eve/flat/chunk.cljc form 7, off-at).
Attempt 1's leading theory — that attempt 0's partial mint poisoned the session's
starting registry — is DEAD: attempt 2 had no partial-mint predecessor and refused on
the same row. The refusal is pin-level (mint-session posture vs flat_io's
reader-conditional protocol arms). fsm_scan's museum run stays gated on it; the fix
route is stream 1's (the landing produces these records via byform-land's install
bundle, not eve-mint). No records were written by the refused mint.

## BAIL VERDICTS — 2026-11-25 ~14:1x ET (devlink17 bail-trace image, sha 8cb885836996ca45)
Bail-point traces at ksr-rewrite-site's four decline points (scratch-only), windowed
compiles VS_KSR=1 (logs ~/ksr-work/bail-nested.log, bail-fsm.log):
- nested_state: "decline slots0 nil:false" — the entry and template are fine;
  ksr-init-slots returns a NON-NIL table that is empty or duplicate-pathed for
  {:turn 0 :scores {:a 0 :b 0} :streak 0 :best 0}. Discriminator still owed:
  count vs dup (a finer trace rides the next cycle).
- fsm_scan: "decline tpl entry-nil:false" — the registry entry for step IS found;
  ksr-template itself refuses step's {:keys [...] :as s} destructure param.
A finer trace in ksr-template's map-param branch ("tpl-map bad:<kl2> as-nil:<kl1>")
is in the scratch source; harvest14 + devimage18 were launched to read it and are
in flight at this writing (the launching seat was interrupted by a runtime restart;
the chain survived on J and was verified running firsthand). No fix has been applied
for either decline yet. (This entry also closes the bookkeeping gap: the bail cycle
ran but had not been banked when the seat was interrupted.)

## FORM-EQUALITY DIAGNOSIS + FIX IN FLIGHT — 2026-11-25 ~15:2x ET (successor seat 2)
devlink18 trace reads (~/ksr-work/t18/, firsthand): nested_state declines with
"slots0 count:5 dup:true p0:(#object[])". Verdicts:
- ksr-init-slots is CORRECT: 5 slots for {:turn 0 :scores {:a 0 :b 0} :streak 0
  :best 0}, matching a hand-trace of the algorithm. The producer of the decline
  is ksr-slots-dup?: it compares paths by (str path), and a reader keyword
  forms str is the host print #object[] — every same-length path prints
  identically, so dup? fires whenever two slots share a path length.
- The idiom poisons the whole block: 16 sites compared forms via
  (= (str X) (str Y)) — slots-dup?, slot-idx, path-prefix?, the submap-key
  collector, collect-writes, and the state-seq arm/chain comparisons — plus
  keyword-literal tests (= k :keys) / (= k :as) / (= x :else) in ksr-templates
  map-param loop, ksr-bound-syms, and the case-clause walker.
- The house idioms (production analyzer code): structural equality is mx=
  (analyzer.vs, the mx family: symbols by name+ns, keywords by (name) +
  keyword-ns, maps by key lookup, literals by =); a keyword form is tested by
  (and (reader-keyword? k) (= (name k) "keys")) (the ed- destructure parser;
  rd-map-kw?). FIX APPLIED to the scratch source only: all 16 str sites now
  call mx=; the keyword-literal tests use the (name k) idiom. Pre-edit backup
  ~/ksr-work/analyzer-pre19.bak (sha e071c1a45e7b4cb5). harvest15 +
  devimage19 in flight to verify by trace + windowed compile.
- fsm_scan narrowing: the tpl-map trace printed in NEITHER the devlink17 nor
  the devlink18 compile, so ksr-template declines BEFORE its map-param branch
  (flags / head / defn-parts / params / p0 dispatch). The earlier framing
  "refuses the {:keys [...] :as s} param" is narrowed accordingly: the refusal
  precedes the params own branch. tpl-stage traces (twice/head/parts, then
  p1sym/p0map/p0sym) ride devlink19 to name the stage.

## DEVIMAGE19 FATAL + BISECT — 2026-11-25 ~16:1x ET (successor seat 2)
harvest15 completed clean (15,437 defs, stale 0 · doubled 0), but devimage19s
template build FATALED: "the linked module does not validate: function[5092]:
type mismatch: expected i32 but nothing on stack" (bake.wasm; wasm2wat reads
it as "type mismatch in return, expected [i32] but got []" at two adjacent
offsets). All 18 records harvest15 re-minted validate individually, and mx=
is imported by the edited defns as a var-cell global (no signature to
mismatch) — the defect is in one of the edited defns compiled bodies as
linked, not in a record file or an import type. The bake work dir is cleaned
on failure, so the function is not nameable from artifacts.
BISECT RUNNING: scratch source restored to the pre-edit backup, re-applying
ONLY the keyword-idiom fixes (ksr-bound-syms, tpl-map loop, the case-walkers
:else test) + the tpl-stage traces — the 16 (= (str ...) (str ...)) sites are
back to their original text. harvest16 + devimage20 in flight. A VALID link
convicts the mx= substitution set (then: block-local structural equality,
not the analyzer-wide mx=); a FATAL convicts the keyword/trace set.

## BISECT RESULT + CONTROL CYCLE — 2026-11-25 ~16:5x ET (successor seat 2)
devimage20 (keyword fixes + traces only, mx= set reverted) FATALED with the
IDENTICAL signature: function[5092], "expected i32 but nothing on stack".
The mx= substitution set is EXONERATED. Disassembly of the bad bake
(~/ksr-work/bd20.txt) reads the defect directly: func[5092] is a tag-dispatch
trampoline (br_table on a tag; per-arm var-identity check + handler call +
return); two adjacent handler calls (5184, 5185) resolve to 2-byte STUB
functions (sig returns i32, body empty) — the linker had no bodies for two
defs it referenced. All 18 harvest-re-minted records validate standalone;
no record files are missing vs the lane tree; the linker logs no stub
warning. The stubbed defs are not yet named.
CONTROL CYCLE RUNNING: scratch source restored to the byte-identical
pre-edit backup (sha e071c1a45e7b4cb5 — the exact input harvest14 built
devlink18 from, VALID) + harvest17 + devimage21. If the control ALSO
fatals at 5092, the defect is vehicle/records-state drift since devlink18,
not any edit of this seat; if it validates, the shared edit set (keyword
fixes / tpl-stage traces) is convicted and gets bisected within itself.

## CONTROL VERDICT + PRODUCER CONVICTED — 2026-11-25 ~11:4x ET (successor seat 2)
devimage21 (byte-identical pre-edit source, harvest14s recipe) FATALED with
the same function[5092] signature. Every edit of this seat is EXONERATED —
the failure is records-state drift after devlink18. All four builds
(18/19/20/21) stream 7,023 defs / 7,560 modules; devlink21s all.rec is
byte-size-identical to devlink18s (2,132,066 B).
THE PRODUCER: at 08:25 ET — after devlink18 linked — the T18 windowed
compiles (bin/vs compile under an image carrying the analyzer baked) rewrote
two analyzer records in the scratch tree: ksr-walk-top/fn.wasm shrank to a
75-byte $entry stub (589 B file) and auto-walk-analyze/fn.wasm was rewritten
with it. A compile run under a baked-analyzer image persists stub records
for analyzer defns it exercises. The analyzer-only harvests (15/16/17) never
re-minted them — their sources never changed — so every later link carried
the stub: the template trampolines handlers for the walk chain resolved to
2-byte placeholder functions returning nothing where an i32 was required.
FIX APPLIED: both record dirs deleted from the scratch tree (backed up at
~/ksr-work/poison-backup/) so the harvest re-mints them fresh; harvest18 +
devimage22 in flight on the unedited source — a VALID link proves the
producer. STANDING HAZARD for this lane: never link from a records tree
that a baked-image compile has run in without re-checking the exercised
analyzer records first; windowed compiles belong in a throwaway copy.

## CORRECTION + NEXT DISCRIMINATOR — 2026-11-25 ~12:1x ET (successor seat 2)
devimage22 FATALED identically (function[5092]). CORRECTION to the entry
above: the "poisoned stub record" conviction was wrong in its specifics —
harvest18 re-minted ksr-walk-top at exactly 589 B / 75-byte $entry and
auto-walk-analyze at exactly 4,192 B, byte-size-identical to the records I
deleted. Those are the devlink6 builders legitimate outputs for these
defns (thin $entry forwarders; bodies in sibling functions), not poison.
The T18-compiles-as-producer theory is accordingly DEAD, and the record
deletion changed nothing. What stands: the control verdict (unedited
source fatals; all this seats edits exonerated) and the stub-handler shape
in the bad bake. Two inputs still differ between the valid devlink18 build
and every fatal build since: (1) the resident bake compiler — devlink18
baked under the 17,537,986 B pre-18 image; builds 19-22 baked under
devlink18s own 18,623,996 B image (installed by this seat); (2) the trees
persistent .work bake state, which accumulated session/bake fragments
after devlink18 (a banked failure shape in this workspace: empty
emit-cache fragments poisoning later bakes). DISCRIMINATOR RUNNING:
devimage23 = same records, same resident image, .work moved aside
(~/ksr-work/work-purged-22). Valid => the .work state; fatal => swap the
resident image back to the pre-18 backup and rebuild.

## PRODUCER VERDICT — THE RESIDENT BAKE COMPILER — 2026-11-25 ~12:2x ET (successor seat 2)
devimage24: LINK RC=0, byform VALID 18,623,996 B sha 1c5ab857a78ec6af —
byte-identical to devlink18. The only input changed vs the four fatal
builds: the resident compiler image at src/vs/kernel/wasm/valuescript.wasm.
Under devlink18s own image (installed by this seat for the T19 compiles)
the template bake emits the walk-dispatch trampoline with two handler
bodies stubbed (function[5092]); under the CP18 baseline image
a1e26109de831770 — the resident image throughout the predecessors whole
devlink14-18 chain — the same records bake a valid template and reproduce
devlink18 byte-for-byte. Verdict: image18 is a sound compiler for programs
but cannot bake its own successors template; the self-bake break lives in
the KSR-era analyzer compiling the templates dispatch defn. Not this lanes
fix target (stream 1s compiler line owns it); the lanes operating rule,
now proven: BAKE ONLY UNDER a1e26109 (or another known-good baker) —
install a fresh devlink as resident only for windowed compiles, restore
a1e26109 before any link. All earlier theories are closed: edits
exonerated (control), mx= exonerated (bisect), records exonerated
(byte-identical re-mint), .work exonerated (purge build still fataled).
NEXT: re-apply the full decline-fix set to the scratch source, harvest19 +
devimage25 under a1e26109, verification compiles, port, merge integration
tip (eve-mint gate lifted per coordinator REPLY 11:11 ET), museum A/B on
nested_state + fsm_scan.

## VERIFICATION INTERIM ON DEVLINK25 — 2026-11-25 ~13:2x ET (successor seat 2)
devlink25 (fixed analyzer, baked under a1e26109): LINK RC=0, 18,627,072 B
sha fb4e16c740d13802. Windowed compiles, VS_KSR=1 (logs ~/ksr-work/t25/):
- nested_state: the rewrite FIRES — awa/walk-top/site traces print and NO
  decline line follows (slots0 decline dead; the mx= fix holds at the
  producer). But the compile then SPINS: 27+ CPU-minutes in a later phase
  vs ~1 minute for the whole t18 compile (rewrite declining). Killed.
  Analysis traces all complete before the spin, so it sits in emit/link of
  the rewritten form or a post-walk phase. Discriminator in flight:
  walk-done trace (sites count at ksr-walk-top return) on devlink26.
- fsm_scan: compiles clean (RC=0, ~3 min) but still declines at tpl. Its
  single tpl-stage line carries no stage2, and every other defn in the
  file has one param (their probes die at the params-count check, before
  stage2) — so the printed stage line may not be steps at all: steps own
  call may die at the entry guard (twice-defined / nil form) before any
  trace. Discriminators in flight on devlink26: tpl0 (qname + form-nil +
  twice at ksr-template entry) and tpl-stage15 (params count after parts).

## DISCRIMINATOR READS ON DEVLINK26 — 2026-11-25 ~13:5x ET (successor seat 2)
fsm_scan (~/ksr-work/t26/fsm-on.log): the tpl decline is at the REGISTRY
ENTRY, not in extraction. tpl0 for museum.fsm-scan/step reads
form-nil:true twice:true — ksr-note-def! has replaced steps entry with
[q nil [:twice-defined]] before any template call; the guard
(or (nil? form) (ksr-vec-has? flags :twice-defined)) fires on both. runs
own probe is healthy (tpl-stage15 pcount:1, dies at the count check).
nested_states round entry is clean (form intact, twice:false, pcount:2,
template extracts). Variant sweep under devlink26 (~/ksr-work/diag/):
step still flags with a minimal case, with NO case, and with a SYMBOL
param — case, the destructuring param, and body shape are all EXONERATED.
What survives: step is re-noted with a non-mx= form while the walk is not
busy (the only path to the replacement in ksr-note-def!). Prime suspect:
the analyzer re-presents the defn in expanded form (defn -> def+fn is in
note-defs own head set) during its analysis pipeline. Discriminator
riding devlink27: note2 trace printing old/new head names + old-form
nil-ness at every re-note.
nested_state: the spin is INSIDE ksr-walk (walk-top prints, walk-done
never does; 6+ CPU-min and counting when killed) — i.e. inside
ksr-rewrite-site or its callees after the template extracts. rw-post
traces (writes / state-seq / materialize) riding devlink27 to localize.

## FSM PRODUCER CONVICTED + FIX APPLIED — 2026-11-25 ~14:2x ET (successor seat 2)
note2 traces on devlink27 (~/ksr-work/t27/fsm-on.log) convict the mechanism:
the analyzer re-presents EVERY defn as (def name (fn ...)) during its own
pipeline, and ksr-note-def! is called on the expanded form. For
museum.fsm-scan/step the re-note reads old-head:defn new-head:def
busy:false — walk not busy, forms not mx=, so the entry is replaced with
[q nil [:twice-defined]] and every later template call declines at the
guard. Survival is timing luck: round (nested_state) and run (fsm_scan)
got their expansion re-notes while auto-walk-busy was set (their bodies
engage the walk) and were ignored under the busy rule; steps body engages
no walk, so its re-note landed unguarded. java.lang.Character shows the
same defn->def re-note pattern across the board (busy:false) — every
site-less step defn in any program is exposed.
FIX (scratch, riding devlink28): a new clause in ksr-note-def! before the
:else — a re-note whose old form heads defn/defn- and whose new form heads
def, same qname, is the analyzers own expansion re-presentation, not a
redefinition; the raw defn form is kept (its params carry the
destructuring the template reads). Genuine redefinitions (any other head
pairing, or a second raw defn) still nuke the entry as before.
nested spin: still open — no rw-post milestone prints, so the loop is in
one of the four body walkers (all-bound / all-syms / form-has-sym? /
collect-writes) or the guard span before them; entry traces on all four
ride devlink28.

## FSM FIX VERIFIED; SPIN NARROWED — 2026-11-25 ~15:0x ET (successor seat 2)
devlink28 (note-def fix aboard): fsm_scan now reads tpl0 for step
form-nil:false twice:false, tpl-stage15 pcount:2, tpl-stage2 p0map:true —
the entry survives the expansion re-note and template extraction runs
into the map-param branch for the first time. The compile then spins in
the same post-site region as nested_state: no walker entry trace
(all-bound / all-syms / form-has-sym? / collect-writes) ever prints, and
the map branch itself is all bounded loops over a 4-child map form, so
the loop sits in {template return -> slots0 -> slots -> gens -> keys-ok}
or in the test-phase walk of the prelude. Bisect prints rw-tpl-ok (site,
after template returns) and rw-keys-ok (after the keys-ok binding) ride
devlink29. Both step-(1) declines are now fixed at their producers
(slots0 by mx=, tpl by the note-def clause); what remains before the port
is this spin, then slot-shape verification in the artifacts.

## CORRECTION + INSTRUMENT CHANGE — 2026-11-25 ~16:1x ET (successor seat 2)
The spin is real (flat RSS, CPU advancing 1:1 for 10-34 min, reproduced
by the minimal fsm_symparam shape: symbol-param step, 5-key flat init,
empty keylocals) but its LOCATION is not yet measured, and two of my
earlier location claims are withdrawn as unproven: the guests stdout is
block-buffered (~13 KB flushes), so every milestone after the last flush
was invisible — "inside ksr-walk" (from walk-done not printing) and
"in {slots0..keys-ok}" (from rw-keys-ok not printing) both rested on
buffered reads. What is actually known: traces flush through rw-slots0
n:5; a site whose rewrite proceeds past the template stage makes the
compile burn unbounded CPU at flat memory; a declining site (t27 fsm)
completes in ~3 min. Also banked: two orphaned guests from killed chains
burned 27 and 34 CPU-min and starved later compiles — check for chain
orphans before every launch. Instrument change riding devlink31: all
KSRTRACE points now go through ksr-tap (spit "ksr-trace.txt" :append,
catch :default fallback to println) — an unbuffered file channel in the
compile cwd.

## SPIN BISECTION (crash-probes) — 2026-11-25 ~17:5x ET (successor seat 2)
The ksr-tap file channel is dead: the compile sandbox refuses spit at
load level (X row "spit", RC=75 on devlink32). Method switched to
crash-probes — a (throw "KSRPROBE ...") at a defn entry in the scratch
image; the minimal fsm_symparam compile reaches the site in ~1 min, so
each verdict is cheap. Verdicts: devlink34 (probe at ksr-state-seq
entry) — probe never fires in 4:21 CPU-min: state-seq is never entered.
devlink35 (probe at ksr-collect-writes entry) — never fires in 4:31:
collect-writes is never entered. The non-terminating computation is
therefore in rewrite-sites guard span (ksr-all-bound / shadow and free
scans / ksr-all-syms / ksr-form-has-sym?) or in the slots/gens/keys-ok
bindings — all bounded on paper, so one of them differs at runtime from
its source reading. Probe at ksr-all-bound entry rides devlink36.

## SPIN CONVICTED + FIXED — 2026-11-25 ~18:3x ET (successor seat 2)
Crash-probe bisection (state-seq, collect-writes, all-bound entries
never reached; slots-done binding never reached) cornered the loop into
{decline check, slots, xs}. Producer: ksr-slots-dup? — its inner j-loop,
on exhausting without a match, recurs (+ i 1), but recur targets the
INNER loop, rebinding j := i+1 forever; the outer i never advances. Any
site reaching the decline check with distinct slots spun. The defect was
latent under the old str comparison (which false-positived a duplicate
on the first pair and returned at once — the original slots0 decline);
the honest mx= comparison exposed it, which is why the spin appeared
exactly when the declines were fixed, on both step-(1) shapes.
FIX (scratch, riding devlink38): the inner loop now returns a boolean
and the outer loop recurs — same predicate, terminating shape. The
block should be audited for the same cross-loop recur pattern before
the port (the other nested-loop defn, ksr-path-prefix?, is verified
correctly shaped).

## DUP FIX VERIFIED; REWRITE RUNS END-TO-END; LINK ARITY DEFECT OPEN — 2026-11-25 ~19:1x ET (successor seat 2)
devlink38 (slots-dup fix): the rewrite now executes fully on all three
shapes — traces read enter collect-writes, rw-post-writes, rw-post-state,
rw-post-mat on the minimal shape. The compiles then fail at link:
"X 2 0 1569 Wrong number of args (3) passed to a fn" (RC=75), all three
probes. Discriminators: VS_KSR=0 control compiles clean; a bare-body
variant (step body = s) fails identically, so the defect is in the site
skeleton (loop / if / recur / materialize), not the compiled body; a
site-less file compiles clean under KSR=1, so it is not a prelude
rewrite. The skeleton construction reads correctly on paper (loopbinds
pairs + (seq coll); recurargs = chain elements + (next xs); inner let
[elem (first xs) bindvec] (recur ...); (if xs inner result)) — the
emitted form itself is being dumped via vs-form-to-string at the walk
call site, riding devlink39, to name the bad call.

## LINK ARITY CONVICTED — 2026-11-25 ~19:5x ET (successor seat 2)
ksr-rewrite-sites return built the loop form with accumulator-4 given
THREE arguments (loop, loopbinds, if-form) — the throw "Wrong number of
args (3) passed to a fn" fired inside the site after materialize (hence
rw-post-mat printed but no form ever returned; form dumps at the walk
call site never fired because the site never returned). The X row was
the windowed analysis reporting the sites throw. FIX (scratch, riding
devlink41): accumulator-4 -> accumulator-3 at that one call. This is
the fourth producer fix of the seat: (1) form equality via str ->
mx= + keyword-name idiom (16+3 sites), (2) ksr-note-def! def-expansion
clause, (3) ksr-slots-dup? cross-loop recur, (4) accumulator arity.

## ACCUMULATOR FIX VERIFIED ON MINIMAL SHAPES; odd? CONVICTED — 2026-11-25 ~20:2x ET (successor seat 2)
devlink41: fsm_bare and fsm_symparam COMPILE under VS_KSR=1 (RC=0) —
the rewrite fires and links. The museum probes failed with a new X row
naming odd?: the block called the program-side (odd? ...) in three
places (case-walker default parity x2, a pairs-parity x1). The
analyzers own house rule (leg-assoc-odd? comment, src/vs/analyzer.vs
~3423) bars a bare odd? from compiler members — the pair link does not
serve it; parity is (= 1 (bit-and n 1)). The minimal shapes never
exercised those paths (no case-with-default, no pairs form), which is
why they compiled. FIX (scratch, riding devlink42): all three calls
replaced with the house idiom. Fifth producer fix of the seat.

## FSM STATE-SEQ DECLINE CONVICTED — 2026-11-25 ~20:5x ET (successor seat 2)
devlink42: nested_state FIRES (rw-post-mat); fsm_scan declines at
state-seq. Shape bisection on the resident image (variants of step):
case-only fires, let-only fires, let+case fires, keylocal case test
fires; a cond arm carrying an (assoc s ...) write inside a case arm
DECLINES (fsm_vwrite). Producer: ksr-states cond gate tested the :else
marker with a bare (= (form-nth form (- n 2)) :else) — a reader keyword
FORM compared against a keyword VALUE, never true at this pin, so every
:else cond read as :else-less and declined (correctly-shaped conds in
value position hit the same defect in ksr-vals cond gate, which also
used a bare (even? ...), as did one more cond walker). The arms own
else? scan already used the house idiom — the gates did not. FIX
(scratch, riding devlink43): both :else gates use (reader-keyword? +
(name ...) = "else"); both even? calls use (= 0 (bit-and n 1)). No bare
odd?/even? remain in the block. Sixth producer fix of the seat.

## EMITTED-COND :else CONVICTED — 2026-11-25 ~21:2x ET (successor seat 2)
devlink43: fsm fires (cond-gate fix holds) but the link refuses the
rewritten form — "vs-analyze: unsupported form ?". Shape bisection:
case-with-direct-assoc-arm compiles; cond-only-with-write fails. A
skeleton dump of the emitted form (scratch ksr-skel, since removed)
shows the per-slot (cond test val :else val) with its :else element a
CODE-SIDE keyword value, not a reader keyword form: ksr-states cond
arms loop stored the bare literal :else as the else arms test, and the
analyzer proper has no rule for a bare host keyword inside a form (the
same form-vs-value wall as the (= form :else) declines). FIX (scratch,
riding devlink45): the else test is stored as (reader-keyword "else"),
the house constructor. Seventh producer fix of the seat. Remaining
verification: vcond + fsm_scan + nested_state compile AND run correct
on devlink45, then the port (strip taps, block + records to the branch,
merge CP21 tip 48a3ecf8db, museum A/B vs the CP21 scoreboard lineage).

## STEP (1) PORTED TO THE BRANCH — 2026-11-25 ~22:0x ET (successor seat 2)
All seven producer fixes are on grok/keyed-state-z with harvested
records: (1) form equality via str -> mx= + keyword-name idiom,
(2) ksr-note-def! def-expansion clause, (3) ksr-slots-dup? cross-loop
recur, (4) accumulator-4 -> accumulator-3 at the site return,
(5) three bare (odd? ...) -> house parity idiom, (6) cond :else gates
(keyword idiom) + two bare (even? ...), (7) emitted cond :else stored
as (reader-keyword "else"). All KSRTRACE/ksr-tap instrumentation
stripped. Verified on the stripped image (devlink46, baked under
a1e26109): fsm_vcond compiles and runs {:words 1}; fsm_scan and
nested_state compile with the rewrite fired. Records harvested in the
lane tree (session-start with explicit --builder/--records; the 68
span-stale orphans cleared by delete + re-mint). Records check reads
stale 0 / doubled 0 — read through a vs-named layout: run from the
repo root directly, records.py resolves sources via the two-levels
rule to ~/vs (PARs tree) and reports a phantom stale 68; that reading
is an invocation defect, not a tree state. Next: merge the CP21
integration tip 48a3ecf8db (coordinator steer 16:12 ET), then the
step-(1) museum A/B vs the CP21 scoreboard lineage.

## CP21 MERGED — 2026-11-25 ~23:5x ET (successor seat 2)
Merged the CP21 integration tip 48a3ecf8db (coordinator steer 16:12
ET) into grok/keyed-state-z. Zero source conflicts (analyzer.vs
auto-merged: CP21s SBV/ZH regions and the KSR block are disjoint;
verified 56 ksr defns + VS_KSR in GUEST_SWITCHES post-merge). All
1,523 conflicts were records: resolved to CP21s versions, then the
analyzer and core records re-derived in-tree (session harvests;
two vs.core span-stale orphans cleared by delete + re-mint). Records
check on the merged tree: 17,594 definitions, stale 0 / doubled 0
(read through the vs-named lane-check layout). Next: the step-(1)
museum A/B on nested_state + fsm_scan against the CP21 scoreboard
lineage — allocations must fall from the census floors (152.48 /
75.02 per unit), no other category rises, hashes = refs.tsv.

## STEP (1) MUSEUM A/B — 2026-11-26 ~00:56 ET (successor seat 2)
Builder a82bb3c18186988e (devimage47: byform-link of the merged CP21
tree, KSR aboard), museum size m, w=1, VS_F6=0, hashes vs refs.tsv.
nested_state (c17): KSR off 144.91 allocs/unit -> KSR on 14.45 —
a 10.0x fall, hash yes both arms (a5cbc5c9120e3d7a). The off arm
digit-matches the lineage baseline (144.91 on devlink14).
fsm_scan (c10): KSR off 302.98 -> KSR on 249.09 — a 17.8% fall,
hash yes both arms (8a82a27e49349798). The captured share (~54/unit)
matches the censuss state-attributable share (75.02 orig -> 13.35
floor = ~62/unit on the CP18 pair); the remaining ~249/unit on this
builder is per-char interop/seq work outside the state rewrite, and
this builders off-arm base (302.98) sits well above the CP18-pair
census base (75.02) — a builder/route difference in the interop
layer, not a KSR regression: on one builder, on vs off, the claimed
category falls and the hash holds. fsm_scan runs only through the
scratch trees vs run route (the lane trees corpus refuses the
devimage on unresolved interop callees; raw artifacts lack the host
layer) — its row should be re-read on the CP21 pair when stream 1
lands the package. No other category was run in this A/B (the bar
for the package run is the landing lanes full-museum pass).
Step (1) is complete: both shapes fire, link, run correct, and
allocate less with the switch on. Remaining lane queue: R1/step (3)
gating (re-derive the record_reduce keyword-read share before
designing ->Record init).

## R1 ABLATION — GROK'S KEYWORD-READ SHARE IS DEAD; THE CLIFF IS FULL OBSERVATION (2026-11-26, successor seat 3)

Re-derived at the current pin (branch 710e75cc82d7 lineage; builder
a82bb3c18186988e = devlink47, the merged-tree devimage of the step-(1)
A/B; J; VS_F6=0; probes in ~/ksr-work/r1/, logs r1/{small,big,pass,vp,
expr,mm-small,disc-small,acc-small}.log). V0 = record_reduce verbatim:
hash = refs.tsv at s (346374c595489294) and m (97bade0874661f39);
allocs 491.67/unit @s, 492.37/unit @m. (The census's 360.37 was builder
a1e26109; like fsm_scan, the base moves with the builder — every share
below is within-builder a82bb3c1.)

Decomposition (allocs/unit @s; @1000 arms agree within noise):
- fold/seq overhead (vseq, vonamedlong): ~4.4 (0.9%). The named-fn call
  path is EXONERATED twice: vnamed (anon step) and vnamedlong are
  digit-identical to V0 / vseq respectively.
- ->Stats construction with no reads feeding it (vctor): 67.34 (13.7%).
- Field reads feeding the constructor, laddered (vctoracc 1 read ~80;
  vpnsum 2 reads 90.98; vpnsumlo 3 reads 100.98; vp4expr 4 read
  expressions / 3 distinct fields 110.98): ~+11 per read.
- THE CLIFF: v0pass (V0's body, lo/hi read and passed through, no
  min/max) = 491.80 — the 4th DISTINCT field read, completing a read of
  every field of the record the step rebuilds, costs +391 (79.4%).
  Discriminator: vp4expr reads :lo twice and never :hi (4 expressions,
  3 distinct fields) and stays on the ladder at 110.98 — the trigger is
  the distinct-field set covering the record's full field set, not the
  read count. Mechanism (named, not yet instrumented): a step that
  fully observes the record it rebuilds loses the cheap record shape —
  the record is materialized/copied whole per step.
- Keyword reads per se (vreadrec, 4 reads into + over prebuilt
  records): 46.12 total (~11/read — the same ~11 as the ladder).
  Positional reads (vreadvec, nth on vectors): 6.12. The accumulator
  flow of the record is EXONERATED (vacc, 4 reads on the acc record,
  no ctor: 48.81).
- min/max: vreadmin (2 kw reads -> min/max, vector acc) 215.61 vs
  vreadplus (same fold, +) 27.62 vs vminmaxvec (min/max on nth reads)
  5.45 — a generic-dispatch premium of ~188/pair EXISTS in that fold
  shape, but it does NOT occur in record_reduce's own shape: V0 minus
  v0pass (the pair removed in situ) = -0.13. Record_reduce pays no
  separable min/max cost; do not attribute any of its 492 to min/max.

VERDICT: grok's R1 claim (field reads ~68% of record_reduce, ~40
blocks/read) is DEAD at this pin. Field reads are ~11 each, ~7-9% in
total. What record_reduce's allocations actually are: ~79% the
full-observation cliff, ~14% construction, ~7% the reads, ~1% seq.
The number grok measured (~68%) is real; its attribution was wrong —
it is the cliff, not the reads. Step (3) is therefore NOT gated in by
the read share. Corrected gate evidence for the coordinator: the
step-(3) slot shape (vslot: fields as loop locals, ->Stats built once
at the end) measures 0.92 allocs/unit @m with the identical result —
it captures the cliff too, because slot reads are not record reads
and the record is never fully observed per step. Whether step (3)
proceeds on that corrected mechanism is the coordinator's call; the
lane's queue continues with step (2) either way.

Also banked: (nth record i) throws "nth: unsupported collection type
0xed" — records have no positional read at this pin, so no source-level
nth rewrite can substitute for the analyzer treatment.
Provenance: tree grok/keyed-state-z @ 710e75cc82d7 (J, ~/keyed);
builder a82bb3c18186988e (devlink47 byform.wasm installed in the
scratch tree ~/ksr-home/vs, restored to a082799cc544961f after);
wasmtime 45.0.1 + wabt 1.0.39 via ~/tools/bin and the tree's
node_modules/.bin; fresh repro = the probe ladder above, every arm's
result verified against V0's [n sum lo hi] or an arithmetic identity.

## STEP (2) LANDED — loop sites: map_loop_state and bank_sim to ~0 (2026-11-26, successor seat 3)

The KSR rewrite now fires on the loop shape
(loop [.. s <literal map> ..] (if test (recur .. (step s extra?) ..) exit))
beside the step-(1) reduce shape. New in src/vs/analyzer.vs (8 defns):
ksr-loop-map-init? (ksr-has? now also engages the walk on a loop holding a
literal-map binding), ksr-exit-form / ksr-exit-list / ksr-exit-coll /
ksr-exit-binds-root? (the read-walk for the test, the exit, the step call's
extra arg and the non-state recur args: (:k s) / (get s :k) / (s :k) become
slot reads, a bare s becomes one materialization at that position; refusal on
fn / quote / syntax-quote / set positions, a let or loop binding the state
name, a non-literal key, or an arity the read cannot settle),
ksr-template-loop (ksr-template's two-param contract, or a one-param step: a
symbol param, or a {:keys [...] :as s} param whose keylocals are the
[name [keyword]] pairs, built exactly as ksr-template builds them),
ksr-loop-state-idx, ksr-rewrite-loop-site; ksr-walk's loop case attempts the
rewrite after its children are walked. The step body compiles through the
existing ksr-state-seq over slot locals; the generated shape is
(loop [.. slot bindings ..] (if test' (let [extra? step-temps] (recur ..
chain' ..)) exit')).
Capture guards beyond step (1)'s: the step body may bind a keylocal name
(see the ksr-val fix below) but never the root, the elem, or any site local
(the read-walked recur args evaluate inside the generated let's scope), and
the elem name may not collide with a site local.

Two shared-machinery fixes the exhibits forced, each re-derived before it
was designed:

1. ksr-val resolved a body-bound symbol through the keylocal table even
   when an inner let had bound that name (map_loop_state's step rebinds vy,
   a keylocal): the slot read replaced the let's value. ksr-state's let
   case emits body bindings under their original names into the generated
   bindvec and records them in ctx env, and ksr-value-set was already
   env-only, so the one wrong lookup was ksr-val's. It now consults env
   first (an env-bound symbol stays itself; a free symbol still reads its
   keylocal). The change is a no-op for every step-(1)-admissible body —
   step (1)'s scan refuses bodies that bind keylocal names, so their env
   never holds one — and ksr-rewrite-site's own scan is unchanged.

2. LATENT STEP-(1) DEFECT, proven at this pin: ksr-state's if merge (and
   the case merge, same shape) treated both arms assigning mx=-equal
   values to a slot as the slot keeping its ENTRY value, silently dropping
   the agreed write. Provenance: tree grok/keyed-state-z at a32787a6d8,
   builder devlink50 sha e337d618582c19c7 (baker a1e26109), wasmtime
   45.0.1, wabt 1.0.39, J. Witnesses: a pure reduce site,
   (if (pos? x) (assoc s :a 1) (assoc s :a 1)) over [1 -1 1] from entry
   :a 0 — VS_KSR=0 answers 1, VS_KSR=1 answered 0; a loop ladder rung
   whose arms spell the same :a write as update/inc and assoc/inc —
   0 for 10; map_loop_state's :x (both arms assoc :x nx) — 0.000000 for
   500.000000. Step (1)'s exhibits never hit it: fsm_scan merges through
   cond and bank_sim through cond->, both of which compare against the
   entry chain (sound), and the when merge is sound; only the if and case
   merges shortcut on arm agreement. Fix: on agreement the merged element
   is the agreed arm value (the then arm's, resp. the default arm's), not
   the entry chain element. Both witnesses and the exhibit read correctly
   on the fixed build, and the step-(1) exhibits reproduce their step-(1)
   numbers exactly (below).

MUSEUM A/B (the bar): builder 9be01515373548f3 (devlink51: this tree's
records linked under baker a1e26109), bench/museum/run.sh on the scratch
copy of this tree, sizes s and m, w=1, VS_KSR exported per arm (the base
set does not unset it), hashes against refs.tsv:

  probe           size   VS_KSR=0 allocs (per unit)   VS_KSR=1 allocs (per unit)   hash
  bank_sim        s      6,485,352 (64.85)            287 (0.00)                   yes/yes
  bank_sim        m      65,106,546 (65.11)           287 (0.00)                   yes/yes
  map_loop_state  s      9,813,654 (98.14)            220 (0.00)                   yes/yes
  map_loop_state  m      98,152,125 (98.15)           223 (0.00)                   yes/yes
  nested_state    s      7,163,706 (143.27)           599,590 (11.99)              yes/yes
  nested_state    m      72,454,317 (144.91)          7,225,512 (14.45)            yes/yes
  record_bodies   s      20,400,584 (204.01)          20,400,584 (204.01)          yes/yes
  record_bodies   m      204,000,576 (204.00)         204,000,576 (204.00)         yes/yes

Claimed categories fall to the floor (bank_sim c10, map_loop_state c17:
a constant few hundred allocations at any n — the one-time materialization
and program constants); no other measured category rises (nested_state
reproduces step (1)'s 144.91 to 14.45 exactly; record_bodies, step (4)'s
exhibit, is digit-identical in both arms). Correctness ladder on the same
build, identical on/off: three hand loop probes (assoc-only destructured
step; if with asymmetric assoc arms; -> with update), the if-merge witness
above, bank_sim's result map and map_loop_state's result vector at n=1000.

fsm_scan and record_reduce do not run on this route with ANY devimage:
both arms fail identically (rc 1/4, the probes' form-7 tripwires over
unresolved interop callees), and the control run on the step-(1) builder
a82bb3c18186988e (devlink47, no step-(2) code) fails the same way on this
tree — a property of the merged tree's run route with a devimage
installed, not of this change. Their readings remain the CP21-pair
re-read owed at stream 1's landing, as banked in step (1).

Records: 17,602 definitions (17,594 + 8 new), stale 0, doubled 0, checked
through a vs-named layout on the ported tree. The port is analyzer.vs +
the vs.analyzer records only (1,110 modified, 155 new, 144 stale built/
cache files pruned — byte-identical to the scratch tree the A/B ran on).
The branch's installed image is untouched (e42c97f1484e4f05); pair
production stays stream 1's.

## STEP (3) LANDED — 2026-11-26 (seat 5)
ksr-rewrite-rec-site: a reduce site whose init is a literal ->Rec call over pure init args and whose named step rebuilds the same record from field reads at every exit now carries the record fields as loop locals in defrecord order (new ksr-recs registry noted by ksr-note-def!; ctx gains a 6th element rec-info; ksr-state gains a constructor case so a step-internal ->Rec over slot-carried values compiles to the successor chain); the record is built once at the site exit. Declines: init not a literal ctor call at the site, a step exit that is not the same ctor, foreign ctors in the step body.
MEASURED (route: pre-merge scratch lineage, ksr0 records with sound Long, + devlink52b image — VALID 18,852,838 B sha fb1e72d623f283a9, linked from the step-3 records under baker a1e26109 — bin/vs run, F6=0, w=1; results identical VS_KSR=0 vs =1 everywhere):
- record_reduce verbatim (v0 is the exhibit source): 491.67 -> 15.25 allocs/unit at s. Native-init twin v0lit: 111.51 -> 15.09 at s; 112.35 -> 15.87 at m.
- The exhibit file itself at 1000 (battery regress leg, this route): 507.20 -> 30.49/unit, rc 0 both arms. On the merged route the exhibit still trips — see the Long/class-for conviction (status file, seat 5); that is the CP21-pair re-read stream 1 owes, not a step-(3) defect.
- Decline control v0decl (init let-bound): 111.51 in BOTH arms, digit-identical — the site declines exactly where it must.
- Floor: the hand loop shape vslot reads 0.92/unit at m in both worlds; the rewrite residue (~15/unit) is the reduce + seq + step-call frame a site rewrite by design leaves. The record-attributable share is captured: ~96 of the native 111.51, ~476 of the boxed 491.67.
- Regression battery (step 2s, tree swapped to the A/B tree): ladder rc 0 both arms; ifmerge witness out 1 both arms; bank_sim 67,969 -> 287; map_loop_state 97,012 -> 218; nested_state 141,456 -> 10,953; fsm_scan 299,728 -> 245,293 (the banked state-attributable share only); REGRESS-DONE, BATTERY3-DONE.
HARVEST/LINK: the 11-hunk analyzer diff harvested in the fast-loop session: 63 records changed, diverged 0; records check on this ported tree through a real vs-named copy: 17,609 stale 0 doubled 0. devlink52s first link FATALED (function[5099] invoke/d0 type mismatch — the stub shape) with devlink51 as resident baker; relinked under a1e26109 -> VALID. The baker defect again, not a step-(3) record: a fresh devlink installed as resident baker mis-bakes its successors template.
ITEM 1 SETTLED (the R1 cliff): the +391-at-the-4th-distinct-read mechanism stays DEAD (read ladder flat at +10/read, re-derived digit-identical at this pin: 90.98 / 100.98 / 110.98 at s). The verbatim exhibits 491.67 is REAL and reproduces digit-identical (49,167,348 allocs at s) wherever Long/MAX_VALUE resolves soundly. Discriminator: the INIT VALUES REPRESENTATION — the soundly-resolved interop static-field value flows through ctor + field reads + min/max at ~+380/unit against a native literal, while v0lit reads 111.51 in every configuration (five digit-identical readings across records vintages, images a1e26109/devlink47/devlink51/devlink52b, F6 on and off). Seat 3s ksr-home 491.80/492.37 readings were sound-tree readings, not a scratch artifact; the earlier cache-hazard guess is withdrawn. Sound baselines for this exhibit family: verbatim 491.67 at s (boxed inits), native 111.51.
ITEM 2 CONVICTION (banked in full in the lane status file; reported to the coordinator for stream 1; NOT fixed in this lane): on CP21-lineage records, Long/MAX_VALUE and Long/MIN_VALUE resolve to the java.lang.Long method object (#object[fn]) instead of the field value — the producer of record_reduces form-7 ClassCastException trip on the merged route. Records-side, image-independent (swap matrix: ksr0 records sound under both images; ksr2 records fn under a1e26109). The fields own record is byte-identical at every pin (value.wasm 637168769a0795f7); the resolution-path def vs.interop/class-for changed fn.wasm b03e4eab9f2e (eaf6a790be, sound) -> 15ff57cd1dc0 (48a3ecf8db CP21 tip, fn) and is unchanged through fea6286b68; the whole vs.interop records delta of the lanes CP21 merge equals the CP21 tips own delta — the bad vintage is at the CP21 integration pin, nothing lane-minted.

## STEP (4) VERDICT BANKED — 2026-11-26 (seat 5): record_bodies is an interprocedural pair-step; floor measured; extension designed, not built in this seat
CENSUS (bench/museum/c10-map-state/record_bodies.vs): a loop carries TWO Body records [x v m]; each iteration calls the named fn step, which reads 8 fields across both records, builds a2 by assoc and b2 by ->Body, and returns both in a vector the callers let destructures into the recur args. Baseline re-derived at this pin on the A/B route (ab3, devlink52b): 204.01 allocs/unit at 100000 in BOTH arms (20,400,584), result ["0.994119" "0.310425" "-0.997059" "-0.155212"] — no site fires, digit-identical to step (2)s reading.
WHY NO SITE FIRES (the discriminator): step (2)s loop site admits a recur state argument that is a successor expression in the loop body itself (assoc-chain / ctor / if-merge over the state local). Here the successor arrives as a destructured element of a separate fns vector return — an interprocedural shape none of steps (1)-(3) admits.
HAND FLOOR (rb_slot, the same computation with six double locals and step inlined, identical arithmetic and op order): 28.00 allocs/unit (2,800,436 at 100000; 28,000,428 at 1000000), result identical. So 176.01/unit (86%) of the exhibits cost is the record + vector + step-call machinery — a real prize — and the 28.00 residue is double arithmetic in locals, the numeric-boxing layer, not this lanes.
EXTENSION DESIGN (for the seat that builds it): admit a loop with exactly two record state bindings (ctor inits, rec-info known) whose recur state args come from one let destructuring [s1 s2] from a single call to a named same-ns fn whose form ksr-note-def! has noted, called with the two state locals in binding order plus pure extra args; the step fns body is one let of pure bindings (field reads of its record params, arithmetic over them and the extra args) ending in a vector of two successor forms, each an assoc on its param or that records ctor over reads. Rewrite: slot both records fields (paths keyed [root field] — the two-root generalization of ctx and of ksr-walks read replacement), inline the step lets bindings at the site with reads replaced by slot locals, extract each successor per record through ksr-states assoc/ctor cases, build both records once at exit. Declines: step fn not noted / not single-let / a binding or successor expression that does not walk clean under the two-root read map / more than one call site shape. Expected A/B on this route: 204.01 -> ~28-35/unit, result identical; the full step-(2) battery is the regression gate, and the pair must be re-proven on the CP21 pair at landing like every step.
This seat banks the verdict rather than building the extension: it is the largest single analyzer surgery in the lane (two-root slots touch ctx, ksr-walk and ksr-state together), and steps (1)-(3) plus the item-1/item-2 settlements are this seats landed work. The design above is complete enough to dispatch as its own step.

## STEP (4) LANDED — 2026-11-26 (seat 6): the two-record pair-step, built to the banked design
TARGET LAYER: vs.base. The KSR rewrite is a compiler/analyzer mechanism in src/vs/analyzer.vs with no eve-runtime surface; it is not an eve-level capability. The block stays internal to the analyzer — no names added to any public surface.
BUILT: ksr-rewrite-pair-site admits the designed shape — a loop with exactly two record state bindings (literal ->Rec inits of noted records) whose then-arm is one let destructuring [s1 s2] from a single call to a noted same-ns fn, called with the two state locals in binding order plus extra args walked as values; the step fn is a plain defn (not twice-defined) whose body is one let of plain-symbol bindings ending in a vector of exactly two successors. The rewrite slots both records fields under per-root slot names (ksr$<ordinal>$<root>$<field> — the two ctxs share the entry env and slot reads, so the one-root machinery of steps (1)-(3) carries both), inlines the step lets bindings at the site with field reads of either param replaced by slot locals (ksr-pair-read: reads of the two roots, arithmetic and pure calls over them, the extra args and the lets own earlier bindings; a binding named as a root, a bare root value, a state op on a root, a closure or nested let, or a ctor call declines), extracts each successor through ksr-states assoc/ctor cases (a successor naming the other param, or a foreign ctor anywhere in it, declines), and builds both records once at the exit (a bare state local in the test, the else arm or a non-state recur arg materializes its record from the entry chain). The generated loop is the original loop with slot bindings expanded in place of the two record bindings.
ELIGIBILITY: one enabling change outside the block — ksr-has? gains an ns param and admits a loop whose binding vector holds a ->Rec init of a noted record (ksr-loop-rec-init?). Before this, a ctor-init loop never reached the walk at all, so the exhibit was doubly declined. Declines beyond the design list, all conservative: the step name shadowed by a local or a loop binding; an extra arg or step binding colliding with a site local; a generated slot name occurring in the step body or loop form; the step body referencing a site local outside its params (capture); s1/s2 named anywhere in the step bindings or successors; a recur/test/else expression that does not walk clean under the pair exit map.
EVALUATION ORDER: the successor value forms move to the recur argument positions, exactly as steps (1)-(3) loop sites already move assoc/ctor successor expressions; sound under the designs purity premise for step bodies (pure bindings of field reads and arithmetic), named here as the premise it is.
MEASURED (route: ksr0-lineage records with sound Long + devlink53 image — VALID 19,057,265 B sha 93ee0708004f5a51, linked from the step-(4) records under baker a1e26109 — bin/vs run, VS_F6=0, w=1): record_bodies VS_KSR=0 = 20,400,584 allocs at 100000 / 204,000,576 at 1000000, digit-identical to the banked baseline; VS_KSR=1 = 2,400,436 at 100000 / 24,000,428 at 1000000 = 24.00 allocs/unit at both sizes; the result vector is identical in all four runs. 204.01 -> 24.00/unit: past the designs expected 28-35 and past the 28.00 hand floor — the generated loop carries no step-call frame and no per-step vector, where the hand floor still pays the inlined lets call shape; the +436 constant over the round unit count is the same fixed overhead the floor carries.
REGRESSION BATTERY (same route/tree, BATTERY4-DONE): ladder l0/l2/l4 rc 0 both arms, out 10; ifmerge witness out 1 both arms (the step-(2) if/case merge fix intact); bank_sim 67,969 -> 287; map_loop_state 97,012 -> 218; nested_state 141,456 -> 10,953; record_reduce at 1000 rc 0 both arms, result identical, 507,201 -> 30,494; fsm_scan 299,728 -> 245,293. Every banked step (1)-(3) number reproduces digit-identical.
HARVEST/LINK: the first harvest REFUSED (EOF while reading, expected ) at line 19012) — the site defn was five closes short on its final line; a depth audit over the block isolated it to that line alone (every other segment balanced), five closes appended, whole file depth-0 over 19,011 lines. Second harvest under a1e26109: RC=0, 63+ records refreshed; records check on the ported tree through a real vs-named copy: 17,620 definitions (17,609 + the 11 new defns: ksr-loop-rec-init?, ksr-pair-slot-sym, ksr-pair-slots, ksr-pair-read-core, ksr-pair-read, ksr-pair-read-seq, ksr-pair-exit, ksr-pair-exit-list, ksr-pair-exit-coll, ksr-pair-rec-init, ksr-rewrite-pair-site), stale 0, doubled 0. The port is analyzer.vs + the vs.analyzer records only; the branchs installed image is untouched; pair production stays stream 1s. The pair-site readings remain owed a re-proof on the CP pair at landing like every step.

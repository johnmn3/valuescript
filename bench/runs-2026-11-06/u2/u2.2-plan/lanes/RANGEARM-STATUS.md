# U2.2 RANGE-BY-ARITHMETIC ARM (C-2 arm c) — STATUS

Lane: RANGEARM (Lane M) · branch `claude/vs-1brc-u22-rangearm` ·
tree: /home/john/j/u22-rangearm (J; own clone — the hatch box blocks
ref writes into the shared repo from this seat, banked diagnosis:
git lockfile/ref writes EPERM there; J is this line's working home
in any case). Base: **8fc06ae5fe24** PAIR 1 LANDED (builder
cecae0fb6cd0 / core 22442f1eb37f), identified from
STATUS-U22-FINISH.md (successor pickup) and verified on the fetched
remote ref. Branch pushed at base before first edit.

## Charter

C-2 arm (c): `(range ...)` realized by arithmetic progression inside
the fused fold — `macros.vs` `auto-walk-fold`'s source-arm table
gains the range arm; U2.2-CHANGES ARM row; brief §2.2/§2.5; readers'
canonical-form map ARM-1/ARM-2. The DaVinci rebase's seq-walk row
stands on this arm existing.

## Design (settled by the record; read firsthand at base)

- The range VALUE at pair 1: `prog-h-coll-range` answers a
  `lazy-seq-gen` GENERATOR CARRIER, kind 1, state slots 5/6/7 =
  [start step count] as raw ints — when start, step, count and the
  last value each fit i32 (`prog-h-range-i32?`); core's own reduce
  already reads it arithmetically (`prog-h-reduce-range`, slots read
  via `prog-h-gen-kind` + `frame-slot-int` + `num-long`). The FUSED
  path does not know the carrier: a fused site over a range falls to
  arm 3 and forces the thunk (eager builder up to 2^20 elements,
  32-chunks past it).
- DOOR (core.vs, beside `prog-h-gen-kind`): `rt-range-parts` — one
  run-time door call in the emitted site, C-2's "one run-time door
  test on SRC": answers [start step count] for a kind-1 carrier,
  false for anything else.
- ARM (macros.vs): `-f1-armc` next to `-f1-arm2`/`-f1-arm3`; an
  inline loop with ONE loop var (the cursor) so it fits `-f1-body`'s
  single-nxt recur contract: bind lo/st once from the parts, the
  exclusive end en = lo + count·st computed once, loop while the
  cursor is below (st>0) or above (st<0) en, body nxt = (+ i st).
  Overflow: a kind-1 carrier bounds start/step/count/last to i32,
  so en and every cursor value fit an i64 word with room — no
  overflow is reachable; the argument rides in the code comment.
- DOOR ORDER (C-2's letter): line-range (helper) → rt-indexed? →
  range → cursor walk. The classes are disjoint (a carrier is not
  rt-indexed?, not a LineRange), so the range door's place between
  (b) and (d) changes no other source's arm.
- SPEC comment block above the F1 emitter gains the arm-4 line.

## Deliberate boundaries (narrow reading, named not silent)

Claimed: kind-1 generator carriers = finite integer ranges whose
start/step/count/last fit i32 (incl. the >2^20 lazy `prog-h-lzrange`
shape). NOT claimed, keep arm (d), answers unchanged:

- kind 2 `(range)` unbounded count — brief §2.2 puts it in the
  generators row, not the range row;
- LongRanges past the i32 gate (named carrier, no state slots);
- `num-range` generic numbers (Double/Ratio/BigInt steps — an eager
  builder under a Range-named carrier, no state to read);
- step 0 (Repeat carrier / empty list by construction).

## Proof plan

1. Session-first (session-start from records, per-form): baseline —
   a fused range site on the UNEDITED walk runs arm 3 (carrier
   realized after the fold); after the walk edit, the same site runs
   arm (c): answers equal, `(realized? r)` still false after the
   fold, second fold over the same held carrier equal + still
   unrealized.
2. canonical_form_test: extend the (c) rows — firing (realized?),
   held-var source, negative step, overshoot step, single element,
   the i32-boundary row (answer via (d)), the double-step row
   (answer via (d)). fold_fusion_test stays green (pin).
3. Mint the two edited files (core.vs, macros.vs) serially with the
   lineage builder, records check; probe pair (kernel-rebuild +
   linkstream/byform) in a J heavy-queue slot; run the two test
   files on it.
4. Priced comparison on the probe pair vs the landed pair 1:
   fused consumption of (range N) at N = 10^5 / 10^6 / 5·10^6,
   operation time only, same shapes both pairs.

## Merge hand-off (for the finisher)

Expected take: a clean merge row into pair 3 (the pair whose
contents are still open) or a pair-4 row — three disjoint deltas:
core.vs +1 defn, macros.vs +1 defn + the arms binding + the SPEC
comment, canonical_form_test.vs +rows. No shared form with L-AGG /
L-ENGINE / L-HOOKFWD edits (analyzer.vs untouched).

NEXT: session start on J; baseline arm-3 realization probe on the
unedited walk; then the two source edits via vs src!.

## Baseline (pair 1, compiled probe, 2026-11-08 ~1:45 PM ET)

Probe `.work/rangearm/baseline-probe.vs` compiled on the installed
pair 1 (cecae0fb / 22442f1e) and run under wasmtime:
FUSED-SUM-INC-5 15 · HELD [500500 500500 true true] ·
HELD-STEPPED [333333 true] · STEPPED 16 · NEGSTEP 22 ·
OVERSHOOT 12 · SINGLE 5. Reading: on pair 1 a fused fold over a
held range REALIZES the carrier (arm (d) forces the thunk) — the
state arm (c) must flip to false/false with identical answers.

## FINDING — canonical_form_test's (c) stepped row is miscomputed

`vs/test/vs/canonical_form_test.vs` line 152:
`(is (= 15 (arm-c-stepped)))` with the trailing note
"2 5 8 11, odd 5 11" — 5 + 11 = 16. Pair 1 itself answers 16 for
the identical form via arm (d) (probe STEPPED above). The row as
banked is red on any correct pair, pair 1 included; it will fire
at the finisher's pair-1-final gate. This lane fixes the
expectation to 16 inside its test delta and flags it here for the
finisher.

## Design finalized (exact shapes; sources read firsthand at base)

- core.vs: `(defn rt-range-parts [c] …)` inserted after
  `prog-h-gen-kind` (:6440); slots read exactly as
  `prog-h-reduce-range` reads them (num-long ∘ frame-slot-int,
  slots 5/6/7), `[start step count]` or false.
- macros.vs: `-f1-armc` after `-f1-arm3` (one cursor, exclusive end
  computed once, sign test — fits `-f1-body`'s single-nxt recur);
  `auto-walk-fold`'s arms gain the door in the ELSE of
  `rt-indexed?` (indexed sources' evaluation unchanged; the door
  call happens only on the fall-through path); the F1 SPEC banner
  sketch gains the arm-4 lines.
- Editor: `vs src!` (its program was compiling once-per-build on J
  at STATUS time); L-CORE's exact-text precedent is the fallback
  if it trips.

NEXT: land the three edits via vs src! + save; verify the diffs;
then a compiled expansion/behaviour probe of the edited walk
before the mint.

## Edits landed (2026-11-08 ~2:00 PM ET) — sources a8ab02eb, tests pending this commit

- core.vs: `rt-range-parts` after `prog-h-gen-kind`. macros.vs:
  `-f1-armc` after `-f1-arm3`; the door in `auto-walk-fold` (else of
  `rt-indexed?`); SPEC banner + BETA lines updated.
  canonical_form_test.vs: the (c) stepped expectation fixed
  15 → 16; nine new defns + nine rows (firing/held, negstep,
  overshoot, single, big-past-chunking, wide-past-i32, double-step,
  stage counts, reduced exit).
- EDITOR DEVIATION (declared): `vs src!`'s program compiled
  once-per-build on J for 30+ minutes under load 10–13 without
  landing, so the edits were made by L-CORE's banked route —
  byte-exact payloads extracted from the tree, asserted anchors,
  per-payload and whole-file balance checks (the test file's
  balance invariant is delta-zero: its shipped text defeats the
  naive checker by 6, identically before and after). A src!
  read-back of the edited defs is still owed when the tool warms;
  the mint + probe pair + compiled probes are the real proof.
- One self-caught error, repaired in the same step: the armc
  insert first anchored on the wrong `rt-field` comment (the
  leg-field one, ~1808); caught on diff review, moved to the
  -f1-arm3 anchor and re-verified by hunk position.

NEXT: claim a heavy-queue slot when load < 10 and a slot is free
(6 claims stood at STATUS time, CAP 5, load ~12.5 — no claim
made); run pair.sh with MINT_FILES="core.vs macros.vs"
(PAIR_PHASE=mint first: inspect the records diff, commit sources

- records; then PAIR_PHASE=link); run canonical_form_test +
  fold_fusion_test on the probe pair; baseline-probe + bench-probe
  on both pairs for the firing proof and the priced comparison.

## Queue wait (2026-11-08 ~2:25 PM ET)

- In WAITING as `u22-rangearm` since ~1:54 PM ET. Claim needs
  slots < 5 AND 1-min load < 10 (README, read firsthand). Load has
  since satisfied its side repeatedly (7.6–9.9); slots have not:
  6 stood at 1:54 PM, 5 since ~2:05 PM (u22-gateprep released) —
  ds-completion, region-seg-impl, stm-bb-storms, tier-repair-r3,
  u22-finish hold the five. No claim made; the mint waits for a
  release. Everything upstream of the mint is done (sources +
  tests banked at 1480243f).
- CORRECTION to STATUS 3's editor note: the src program's
  once-per-build compile DID land (~13:52 ET, ~10 min detached,
  src-930dff93 cwasm in the cache). What never answered is the
  read/index leg over the edited files (a read-back of
  rt-range-parts / -f1-armc was started ~2:00 PM; still no output
  at STATUS time). The deviation stands — the tool did not answer
  inside the lane's window — with the mechanism stated correctly.
- fold_fusion_test.vs's header still says "three arms" (prose);
  left byte-stable for the finisher — noted for the report.
- Operator context (MEMORY, Nov 8): the DaVinci rebase now starts
  on pair 1 and rebases AGAIN on pair 3 — this arm's pair-3 row
  is on that path.

NEXT: on a slot release with load < 10 — claim slot.u22-rangearm,
remove the WAITING line, run pair-rangearm.sh mint; inspect the
records diff; commit records; link phase; tests + probes + bench;
RANGEARM-REPORT.md; release the slot.

## Mint attempt 1 → diagnosis → fix (2026-11-08 ~3:10 PM ET)

- The watcher claimed a slot at load 9.59 (slots 4) and ran the
  mint: **core.vs rc 0 · E rows 0 · 554.7 s** (rt-range-parts
  compiles) — **macros.vs E rows 1**: the serial session answered
  `Unable to resolve symbol: rp-t in this context`. pair.sh
  stopped before the records swap (tree untouched); the watcher
  released the slot. Walls inflated ~4× by load 20–30 contention.
- DIAGNOSIS: my `auto-walk-fold` payload bound `rp-t` after `r-t`,
  but the `arms` binding — earlier in the same let — references
  it; a let's bindings see only earlier names. The one E row was
  that form; `-f1-armc` and everything else compiled.
- FIX (ed4bcf3b): `rp-t` now binds immediately after `s-t`, before
  `arms`; the late binding is removed (rp-t: 1 binding + 3 uses;
  binding index precedes the arms index in the file). Read-back
  of the fixed def via `vs src` started.
- All three earlier read-backs landed RC=0 (rt-range-parts,
  -f1-armc, auto-walk-fold as first written) — the editor parses
  the edited files; the failure was semantic (binding order),
  exactly what the mint session exists to catch.

NEXT: watcher re-armed for mint attempt 2 (the diagnosed
mechanism is the only change); then records commit, link,
tests, probes, bench, RANGEARM-REPORT.md.

## STATUS 6 — COMPLETE (2026-11-08 ~4:15 PM ET)

All charter deliverables are banked. The full record is
RANGEARM-REPORT.md beside this file. Summary: arm (c) built
(core rt-range-parts + macros -f1-armc, composed after the
indexed door, verified by vs src read-backs); the arm FIRES
(compiled probes: held ranges answer identically with realized?
flipped true -> false vs pair 1, plain and stepped); boundary
rows verified on compiled probes (big / wide / double / stages /
reduced in the pure shape [15 false] vs pair 1 [15 true]; the
impure counting shape is gate-refused on both pairs, [15 32]);
fold_fusion PASS on the probe pair; canonical_form_test's
runner wall control-proven PRE-EXISTING (original file x pair 1
walls identically); priced: 3.53x / 2.58x / 3.68x on the chained
shapes, range at the fused machinery's floor (7.0 us/el vs the
vector arm's 8.9), bare-reduce parity explained (core's own
arithmetic reduce — never a walk site). Mint clean on attempt 2
(core 337 s, macros 301 s, E 0, stale 0 doubled 0; records
56577ab1); probe pair linked (byform e85af2ad177118e1).
FINDING for the finisher: the banked (c) stepped expectation
was arithmetically wrong (15 for 5+11) — fixed to 16.
Take: merge as one row into pair 3 (or pair 4 if pair 3 froze).

DECLARATION: this lane is COMPLETE. Arm (c) is implemented,
proven and priced on a probe pair built from its own minted
records; the branch is merge-ready.

NEXT: (finisher) merge claude/vs-1brc-u22-rangearm into pair 3.

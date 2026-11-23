# U2.2 RANGE-BY-ARITHMETIC ARM (C-2 arm c) — REPORT

Lane RANGEARM · branch `claude/vs-1brc-u22-rangearm` · base: pair 1
landed, `claude/vs-1brc-u22-finish` @ 8fc06ae5fe24 (builder
cecae0fb6cd0 / core 22442f1eb37f). Probe pair: this branch's
records linked in a heavy-queue slot on j.slaa.us
(linkwork/byform.wasm e85af2ad177118e1, template 7e046129b7391476).

## What was built

C-2's source-arm table had three arms in the fused lowering; the
fourth existed only in the plan. A `(range ...)` source under a
fused chain — `(reduce + 0 (map inc (range n)))`, the DaVinci
seq-walk shape — fell to the cursor walk, which forces the range
carrier's thunk: an eager builder up to 2^20 elements, 32-element
chunks past it, one cons cell per element either way. Arm (c)
consumes the range by arithmetic progression instead:

- **core.vs — the door.** `rt-range-parts`, beside
  `prog-h-gen-kind`: one run-time call at a fused site; answers
  `[start step count]` for a kind-1 generator carrier (the state
  `prog-h-coll-range` stores in frame slots 5/6/7 when start,
  step, count and the last value each fit i32), read exactly as
  core's own `prog-h-reduce-range` reads them; false for any
  other value.
- **macros.vs — the arm.** `-f1-armc`, beside `-f1-arm2` /
  `-f1-arm3`: binds lo/st once from the parts, computes the
  exclusive end `en = lo + count·st` once, and loops one cursor
  `i` while `(< i en)` (positive step) or `(> i en)` (negative
  step); the element is the cursor itself; the body is `-f1-body`
  with nxt `(+ i st)`, so stages, beta inlining and the reduced
  exit are the shared machinery, unchanged. Overflow is
  unreachable: a kind-1 carrier bounds start/step/count/last to
  i32, so the end (= last + step) stays within ±2^33 in an i64
  word.
- **The composition.** In `auto-walk-fold`, the door sits in the
  else of `rt-indexed?` — indexed sources evaluate exactly as
  before; the door call happens only on the fall-through path,
  once per site execution, never per element. Door order is
  C-2's: line-range helper → indexed → range → cursor walk. The
  classes are disjoint, so no other source's arm changes.
- The F1 SPEC banner sketch and the BETA sentence now name arm 4.

Not claimed (named in STATUS 1, unchanged): kind-2 `(range)`
(unbounded — the brief's generators row, not the range row);
LongRanges past the i32 gate (named carrier, no state slots);
`num-range` generic-number ranges (materialized builder, no
state); step 0 (a Repeat carrier by construction). All keep the
cursor walk with identical answers; two are pinned by probe rows
below (wide, double).

One boundary the proofs sharpened: a **bare** `(reduce + 0
(range n))` — no stage chain — is not a walk site at all, and
never needed the arm: core's own `reduce` already dispatches
kind-1 carriers to `prog-h-reduce-range`'s arithmetic loop
(PLAIN-HELD below: unrealized on pair 1 too). The arm's
territory is the fused chain shapes, which were the ones paying
the seq walk.

## Proof

All probes are compiled programs (`.work/rangearm/*.vs` in the
lane's J tree), compiled per pair and run under wasmtime with
identical flags; checksums/answers compared across pairs.

**Firing + answers (baseline-probe.vs).** Pair 1: HELD
[500500 500500 true true], HELD-STEPPED [333333 true] — the
cursor walk realizes the carrier. Probe pair: HELD
[500500 500500 **false false**], HELD-STEPPED [333333 **false**]
— identical answers, the carrier never realized. All other rows
identical on both pairs: FUSED-SUM-INC-5 15, STEPPED 16,
NEGSTEP 22, OVERSHOOT 12, SINGLE 5.

**Boundary rows (probe2.vs; identical answers on both pairs).**
BIG (range 1100000, past the chunking threshold)
[604999450000 false] — realization is partial for chunked
carriers on both arms, so this row pins the answer and the
boundary, not firing; WIDE (step 3·10^9, past i32)
[1683000000000 true] — no state slots, the cursor walk answers
and realizes, as designed; DOUBLE (step 0.25) 1.5 — num-range's
materialized seq, cursor walk; STAGES [4950 100] — each element
staged exactly once under full consumption.

**Reduced exit (probe5.vs).** In the pure fusable shape
(direct-symbol stage and reducing fn, held range): pair 1
[15 true], probe pair [15 **false**] — the fused walk exits at
the reduced answer and, on the arm, never realizes the carrier.
(The counting-stage spelling of this row is refused by the
purity gate on BOTH pairs and answers [15 32] through the
chunked lazy path — measured, and the test row was rewritten to
the pure shape; fold_fusion's r-reduced row pins the same exit
and passes, below.)

**Plain reduce (probe6.vs).** PLAIN-HELD [499500 false] on both
pairs — see the boundary note above.

**Test files on the probe pair.** `fold_fusion` (the campaign's
pin): **pass=1 fail=0 walled=0**. `canonical_form_test`: the
runner WALLS on this file in this environment —
`Unmatched delimiter: ) (line 1091, col 87)`, compile rc 75 —
and the wall is **pre-existing, control-proven**: the original
unedited file on the installed pair 1 walls at the identical
coordinate, as does the edited file on pair 1; the edited file
parses cleanly under `vs src` (arm-c-held and the whole arm-table
deftest read back verbatim). Every (c) row the file carries is
verified by the compiled probes above instead; the file itself
should run at pair-3's gates in the finisher's environment, and
if it walls there too, the wall is the environment's, not this
arm's (same family as L-CORE's banked src/session defects on
this box).

**Mint + records + link.** Mint attempt 1 (load 20–30): core.vs
rc 0 · E rows 0 · 554.7 s; macros.vs E rows 1 —
`Unable to resolve symbol: rp-t` (my `rp-t` temp binding sat
after `arms` in the let's order; bindings see only earlier
names). Fixed (ed4bcf3b: the binding moved above `arms`) and
re-minted (attempt 2, load ~8): core rc 0 · E 0 · 337.4 s,
macros rc 0 · E 0 · 301.0 s, tree check **stale 0 · doubled 0**.
Records commit 56577ab1: 14,274 files — 10,441 pure `built/`
stamp renames, 3,809 modifications, 22 additions, 1 deletion, concentrated in vs.core / vs.macros and their
compiler dependents; that is the mint's harvest shape for
compiler files. linkstream 9 s; byform-link 916 s at load 8–12
(ledger 498 s, inside the 2× guard), BYFORM-LINK DONE.

## Priced comparison (operation time only)

bench-probe.vs, timed inside the program (System/nanoTime,
one warm call, totals over reps), compiled per pair, run
back-to-back in one claimed slot (box load 7.6–8.1 during the
window — contention inflates absolutes on both columns; the
ratios are the reading). Checksums identical across pairs on
every row.

| shape                                                | elements | pair 1 (arm d)         | probe pair (arm c)    | ratio                    |
| ---------------------------------------------------- | -------- | ---------------------- | --------------------- | ------------------------ |
| (reduce + 0 (map inc (range n))), n=200k ×20         | 4.0M     | 99,480 ms (24.9 µs/el) | 28,181 ms (7.0 µs/el) | **3.53×**                |
| same, n=1M ×5                                        | 5.0M     | 99,665 ms (19.9 µs/el) | 38,656 ms (7.7 µs/el) | **2.58×**                |
| (reduce + 0 (filter odd? (range 2 n 3))), n=200k ×20 | ~1.33M   | 20,878 ms (15.7 µs/el) | 5,674 ms (4.3 µs/el)  | **3.68×**                |
| (reduce + 0 (range n)), n=1M ×5 — not a walk site    | 5.0M     | 30,333 ms              | 32,372 ms             | 0.94× (shared core path) |

Floor reference (probe3.vs, probe pair): the same chain over a
**vector** (arm 2) costs 35,436 ms for the 200k×20 shape —
8.9 µs/el. The fused machinery's floor on this box (var-called
stage + reducing fns per element) is ~7–9 µs/el; **arm (c) puts
a range at that floor** — marginally under the vector arm's
number in this window — and removes the cursor walk's
~16–18 µs/el source premium. What remains above the floor is
the walk's shared per-element call machinery, not the source:
that is the wave-2/3 aggregation/engine work's territory, not
this arm's.

## Findings handed to the finisher

1. **canonical_form_test's banked (c) stepped row was wrong**:
   it expected 15 for `(reduce + 0 (filter odd? (range 2 12 3)))`;
   its own note reads "2 5 8 11, odd 5 11" — 5 + 11 = 16, and
   pair 1 itself answers 16 via the cursor walk. The row was red
   on any correct pair; fixed to 16 in this branch. It would
   have fired at pair-1-final.
2. The canonical_form_test runner wall above (pre-existing,
   control-proven) — expect it at pair-1-final / pair-3 gates in
   this environment; it is not introduced by this branch.
3. fold_fusion_test.vs's header still says "three arms"
   (prose). Left byte-stable for the finisher; the count is
   four with this arm.

## Editor deviation (declared)

The house rule is edits via `vs src!`. On this box the tool's
once-per-build program compile took ~10 min detached and its
read/index leg over the compiler files took tens of minutes
more under load 10–13, so the source edits were made by L-CORE's
banked route: byte-exact payloads extracted from the tree,
asserted anchors, per-payload and whole-file balance invariants
(the test file's invariant is delta-zero against its shipped
text — its text defeats the naive checker by a constant, before
and after alike). The deviation is closed by the editor itself:
`vs src` read-backs of all three edited defs (rt-range-parts,
-f1-armc, auto-walk-fold — including after the rp-t fix) return
them verbatim, RC=0, and the edited test file's new defs and
deftest read back verbatim. One edit error was self-caught on
diff review (the armc insert first anchored on the wrong
rt-field comment) and repaired before any commit; the rp-t
binding-order defect was caught by the mint session, diagnosed
from its E row, and fixed — the two-attempt rule held.

## What the finisher must do to take it

Merge `claude/vs-1brc-u22-rangearm` as one row into **pair 3**
(assembly still open) or a pair-4 row if pair 3's contents have
frozen. The delta: core.vs (+1 defn), macros.vs (+1 defn, the
arms composition, the SPEC banner), canonical_form_test.vs
(+10 defns, +9 rows, 1 expectation fix, 1 row rewritten per the
probe evidence), plus the two files' records as minted here
(56577ab1). Nothing in analyzer.vs or jit_wasm.vs; disjoint
from L-AGG / L-ENGINE / L-HOOKFWD / pair-2 work. At the taking
pair's gates: run canonical_form_test (expect the environment
wall noted above, not a verdict on the arm) and fold_fusion
(green on the probe pair here). Note the new (c) firing rows
(arm-c-held, arm-c-reduced) are green only on a pair carrying
the arm — on pair 1 they read red by design: they pin the new
behaviour, the inverse of an introduced regression.

# U7 step 5, part 1: cir-of over unit 1's facts (session, 2026-12-12 ~11:00 PM ET)

Run in the dev-image session (vs-embed, `session exec lazy`): unit 1's TYPE FACTS section from ts/unit-1 a13fcf5210
loaded into vs.analyzer, the scratch typed core (`cost-core-of`, analyzer side, not yet committed) over each analyzed
definition, then `vs.cost.infer/cir-of`, `def-certificate!` and `vs.cost.check/check`. The analyzer hook (§2.2) and the
pin harness runs are not in this receipt; the bin/vs test of u7_no_alloc / u7_conj_loop_bound is not run yet (unverified).

| def | CIR (short) | certificate | check |
|---|---|---|---|
| mix (^:no-alloc) | bit-xor raw/raw over bit-and raw/raw | bound blocks 0, c15 0, claim no-alloc | ok |
| long-add (^:no-alloc) | loop; < inc + all raw | bound blocks 0, c15 0, claim no-alloc | ok |
| conj-loop | loop; conj ["any" "raw"]; count ["any"] | bound blocks 6 + 23/2·n; one p.1 line | ok |
| grows (^:no-alloc) | as conj-loop | refused {:claim :no-alloc :why :exceeds :node 1} | — |

Two choices in cir-of, flagged to the coordinator:
- the definition's result position is consumed (raw), as §2.10 row 22 treats a long result; with "box" there, mix
  was refused :no-bound;
- a vector receiver is unit 1's `[:vec t]` (or `[:tuple …]`) text.

Unit 1 defect found here and fixed at its producer on ts/unit-1 (a13fcf5210): `vs.core/rt-supersede` had no prelude
row, so the conj loops read `[:any [:no-summary "vs.core/rt-supersede"]]` and their frame slots stayed unsolved.

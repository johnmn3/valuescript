# vs.cost.infer with no closure over more than four values: old against new on THE SESSION

**Commit measured:** 50a8ddbf17c on ts/unit-7, against its parent 22579dbc14b. Only `src/vs/cost/infer.vs` changed.

**When:** 2026-12-14, 11:14–11:19 PM ET.

## Why the change

In the linked builder, a closure over more than four values is packed through vs-vector. vs-vector's host leg there
is the INTRINSIC stub, so the call trips. Pair 9a1914f9, the first build of the base landing from 51157c1b803,
stopped every `vs run` at `RUN-TRIP form 0 vs.core/conj-slab-arm`. C measured its call graph, which had three callers
of the packed path in this file (ts/mailbox out/all.md, 11:10 PM ET):
- pass → DIRECT/shape-6 → vs-vector. Its try body read res, table, callees, self, ps and body.
- walk → DIRECT/shape-5 → vs-vector. Its local row read ctx, cv, i, n and sh.
- counted → DIRECT/shape-5 → vs-vector. Its local steps? read nm, x, body, op? and me?.

The rule for builder code is a call, not a closure, past four captures. backend.vs's d-sc-wrap is the precedent.

## The change

- pass's try body is pass-solved, a defn of four params. The try captures res, cir, table and callees.
- walk's row body is row-at [ctx sh n st rule rhs]. The row closure captures ctx, sh and n.
- counted's op? and me? are the defns op-n? and var-is?. steps? captures nm, x and body, and its inner fn captures
  ts, o and nm.

A scratch capture count, outside the repo, read every `(fn …)` and `(try …)` in the five corpus members:
vs.cost.infer, vs.cost.axioms, vs.meter.schedule, vs.toolchain.sha256 and vs.toolchain.meter.
- Before the edit it found exactly the three above over four captures.
- After the edit it found none. The widest left are four: one fn in fresh-src?, scope-terms' loop builder,
  pass's try and record-certificate's try.
- No defn or fn arity in the five has more than six params, the rest ABI's limit (backend.vs's note at d-sc-wrap).

## The equivalence

The method is the one in `docs/receipts/2026-12-14-u7-builder-equivalence/RECEIPT.md`, unchanged:
- one session on the landing's dev image `src/vs/kernel/wasm/valuescript-dev.wasm` (sha256 prefix b8d8a709095eabfe);
- `vs-embed --exec-load abi … session exec lazy session.vs`;
- each file sent as one eval, then a stat.

The nine evals:
1. The old code: 22579dbc14b's sha256, schedule, axioms and infer.
2. The new code: the same three, renamed eqv.*, beside 50a8ddbf17c's infer, renamed eqv.infer. Each file changed
   only its `(ns …)` line and its `[… :as …]` require lines.
3. That receipt's `samples.vs`, byte for byte: the u7 tests' 25 CIRs and 10 typed cores, every public fn compared
   old against new with `=`, and a throw compared by its ex-data.

The session's answer row for the samples eval:

```
R 17 989 171169008 31292 174 692 [:compared 664 :differ 0 :canary [[:canary] 1 2] :out []]
```

- 664 comparisons were made, and 0 differ.
- The planted difference was reported.
- The samples eval ran 231,936 ms.
- The two infer loads took 25.9 s for the old and 28.3 s for the new.

As in the earlier receipt, the dev image serves every core body, so this run says nothing about traps on a pair.
That is P5's measure (docs/type-system/U7-cost-certificates.md §3).

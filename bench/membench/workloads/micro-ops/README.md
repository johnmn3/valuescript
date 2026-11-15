# micro-ops — Track 3, the VS micro-op suite extension

Plan §5: extend `vs/bench/memcost/` into a per-op bytes/op table
for core operations, **each cell predicted in advance from the
boxing census and then measured**, with a small cross-language
subset (Java, Clojure, Node) anchoring the table.

## Pieces

- **`PREDICTIONS.md`** — the predictions, written 2026-10-25
  from the boxing census (`~/workspace/boxing-census-2026-10-24.md`)
  **before** the extended suite was run anywhere. Rows P1–P21
  (VS) plus platform-model anchor predictions. This file is the
  falsifiable half of the deliverable; the pilot's measured
  column completes it, and the report's representation chapter
  marks each census claim confirmed / refuted / refined.
- **`vs/opcost2.vs`** — the extension suite. Same instrument as
  the existing `vs/bench/memcost/opcost.vs` (`vs.memstat` laps,
  200 repetitions, result held through a `reset!` sink; the
  "nothing" row is the harness floor every other row is netted
  against). It carries the cells opcost.vs lacks: dissoc,
  bigint add + construction, small-int vs cached-range vs
  double arithmetic (P1–P6), cons, seq step, string reads,
  swap!/deref, keyword/symbol creation, set conj, transient
  conj!. P13 (reduce) is a composition of P12 + P2 by design.
- **Anchors** — `java/MicroOps.java`, `clojure/micro_ops.clj`,
  `node/micro_ops.js`: the same five op loops (small-int add,
  large-int add, double add, short string concat, small-map
  assoc), each printing a result checksum the work cannot be
  optimized away from. All three were smoke-run at 200,000 reps
  on 2026-10-25 and — by construction of the loops — print the
  **identical checksum `80012488890`**, which cross-verifies the
  three anchors against each other. Bytes/op for the anchors is
  measured by the pilot through the Lane B adapters (JMH/JFR
  for Java; the Node adapter is an estimate, per its label).

## State

- Predictions: **written and banked before any run**.
- `opcost2.vs`: compiles clean with the worktree toolchain and
  executes end-to-end (21 OPCOST rows) on wasmtime. Its printed
  numbers from this box are **not** campaign data (contended
  box, unpinned tree) and are deliberately not transcribed here
  or in STATUS; the pilot produces the official table on the
  server against the pinned tree.
- The pre-existing `opcost.vs` table in its header is dated
  2026-10-17 against core `35bf6049b` — stale relative to the
  current tree; re-measuring it on the pinned tree is part of
  the same pilot pass. PREDICTIONS.md row P11 names a live
  tension between that table and the census for the pilot to
  settle.

# U1 step 3 — the prelude and the instance tables (U1 §2.4): session receipt

Date: 2026-12-11, ET. Branch `ts/unit-1`, on top of step 2
(`06cee23850513c489807f9818f81c011276ede30`). Answers from a dev-image session
(`session exec lazy`); no `vs build` was run (the harvest-fix merge is still
owed before any build).

## What was built

In the TYPE FACTS section of `vs.analyzer`:

- `ty-prelude` — 300 `[name scheme-text]` pairs, declared not inferred:
  the tower names `num-core-name` routes to (all of `vs.core/num-*` from
  `num-arith-name`, `num-cmpbit-name`, `num-unchecked-name`, `num-name`);
  the literal constructors `vs.core/rt-lng-bits`, `vs.core/rt-dbl-bits` and
  `vs.core/rt-vcount` (the §2.4 example, verbatim); the special callees
  `eval`, `load-string`, `apply`, `with-redefs-fn`; the runtime leaves
  (`values-equal`, `lookup-value`, `throw-error`, `js-nth`, `form-count`,
  `seq-to-map-for-destructuring`, …); and the callable core leaves of phase
  0's `census-bare-leaves-top400.txt`. Class names, special-form heads and
  other non-callable leaves of that census carry no entry — they are not
  callees. Step 4's walk extends the list with the `[:no-summary …]` names it
  actually meets (§2.4's census rule).
- `ty-prelude-scheme` — the §2.4 "parsed once, on first use" accessor: builds
  the name→text map into the `ty-prelude-parsed` atom on first call and
  answers the scheme text or nil. This name is an addition beyond §2.3's
  list; flagged for the coordinator.
- `ty-instances` — 234 text rows, one table per predicate: `:Arith` 157
  (the §2.4 bullets over the five number grounds; unions distribute at solve
  time), `:Num` 5, `:Counted` 14, `:Seqable` 13, `:Reducible` 13,
  `:Associative` 5, `:Conj` 9, `:Get` 9, `:Assoc` 5, `:Dissoc` 3. `:Join`
  has no rows: its output is `ty-join` itself (§2.4).

## Session answers

All five check groups answered ok, zero E rows in the run:

- every prelude scheme text reads through `ty-read` and its canonical text
  is stable (`ty-canon` of it answers itself);
- every instance row's type elements read (the one pattern that is not
  itself a type text, `[:named t0]`, is the documented exception — a pattern
  var over a variadic constructor binds the join of the field types, the
  convention the `:Counted` / `:Seqable` rows state);
- `ty-prelude-scheme` answers the `vs.core/num-add` and `vs.core/rt-vcount`
  schemes verbatim and nil for an unknown name;
- the §2.4-pinned `:Arith` rows are present: add of longs is `:long`, div
  of longs is `[:or :long :ratio]`, max of `:long`/`:double` is
  `[:or :double :long]`, quot with a double is `:double`, mul of
  `:ratio`/`:long` is `[:or :bigint :ratio]`;
- the tables' sizes: prelude over 200 entries, instances over 200 rows.

## Declared-shape decisions (for unit 6's checks)

- The unary ops (`inc`, `dec`, `neg`, the unchecked family) carry no
  `:Arith` predicate — §2.1's pred is `[Op T T T]` — their schemes ride
  `[:Num t]` with the identity fn type `[[t] t]`, which is exact on every
  number ground. The promoting `inc'`/`dec'` are exact ground fn types.
- The promoting `+'`/`-'`/`*'` schemes are the plain `:Arith` schemes:
  overflow promotion to `:bigint` is not modeled in U1 (recorded here as a
  known under-approximation; the alternative `[:or :bigint t]` result is
  wrong for doubles).
- `num-sub`'s scheme declares the binary arity only: a scheme's predicates
  bind every arity, and unary minus is `:neg`, not `:sub`.
- Leaves whose result the grammar does not track (transients, `aget`,
  `js-nth`, futures, `ex-info`, …) are declared with an unconstrained
  result variable — the foreign-polymorphic shape — never a bare
  `[:any :dynamic]`, which is outside the Why grammar (`:dynamic` takes a
  name). Cells ride the grammar's one cell constructor: `[:atom T]` serves
  `atom`, `ref` and `agent`.
- A scheme declares the principal arities where a leaf has several.

## Defects found by the session check and fixed at the producer

1. Every prelude entry was missing its closing bracket (299 lines) — the
   def read as one nested vector and the reader failed it at its last
   line. Closed mechanically; the whole appended block now balances.
2. Twenty leaves were declared `[:any :dynamic]`, outside the Why grammar
   (see above); rewritten as result-variable schemes (and `validator`
   given its precise fn-or-nil type).
3. `subvec`'s second arity was a 3-vector, not an arity; rewritten.
4. The `validator` scheme carried one bracket too many inside its text;
   `ty-read` answered nil. Found by counting the stored text's depth.

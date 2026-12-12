# U1 step 2 — the type syntax and THE TYPE TABLE (U1 §2.1, §2.2): session receipt

Date: 2026-12-11, ET. Branch `ts/unit-1`, on top of step 1
(`f340b3051566bbd07d372da37b01e47ad80029e2`). Answers from a dev-image session
(`session exec lazy`), measured this day; no `vs build` was run (the harvest
fix merge is still owed before any build).

## What was built

In the `;; ══ THE TYPE FACTS (type-system U1)` section of `vs.analyzer`, all
`ty-` names per §6: `ty-read` (text → term, nil outside the grammar, never
throws), `ty-text` (term → canonical text, with the §2.1 variable-renaming
walk for schemes), `ty-canon`, `ty-id`, `ty-long?`, `ty-double?`,
`ty-scalar?`, `ty-in-flight`, `ty-entry-get`, `ty-join`, over an internal term
representation of plain vectors, strings and small integers (§2.1, §2.9's
build constraint: no `/`, no integer past i32, canonical ordering bytewise via
`ty-str-lt`).

## Session answers

Every assertion of `test/xfail/type-system/u1/u1_type_table_test.vs`,
replicated verbatim in the session and grouped as the test groups them —
**all eight groups answered ok, zero E rows in the run**:

- canonical text (sorting, flattening, dedup, whitespace, named keys, escapes);
- variable renaming by first occurrence, incl. the predicate-order case and
  the no-quantifier scheme printing as its body;
- outside-the-grammar text reads nil (`""`, `"[:or"`, `":longg"`,
  `"[:or :long]"`, `"[:any :because]"`, `"{:a 1}"`);
- round trips for the test's ten type texts;
- ids: `:long` 0xF2 and `:double` 0xF3 kept, every other kind ≥ 0x100 and not
  scalar, `[:any :eval]` and `:regex` both 0x100;
- in-flight valtypes, incl. `[:or :boolean :char]` sharing one i32 slot and
  `[:or :long :nil]` as tag + the long's slot;
- flat layouts and the nil tag through `ty-entry-get`;
- joins: pointwise collection joins, the tuple-length and named-key-set
  widenings, union past four members as `[:any :union-width]`, Any absorbing.

## Defects found by the session check and fixed at the producer

1. `ty-flatten-or`'s member check was written as a four-argument `if`; the
   analyzer compiled it and answered wrong. Rewritten as nested `if`s.
2. `ty-bad?` called `(nth t 0)` on a possibly empty vector — the empty
   predicate list of a `[:all …]` scheme threw `nth: index out of bounds`
   (surfaced by a direct `ty-term-of` probe after `ty-read`'s catch had
   masked it as nil). Guarded by count.
3. The `:named` duplicate-key check nested two loops whose inner `recur`
   re-entered the inner loop — an infinite loop on any duplicate-free map
   (the session hung; killed and re-derived). Rewritten as one loop over a
   seen-keys vector.

## Not covered here

`:struct` in-flight/flat answers are the no-schema rows (`[0x7f]`,
`[[0 4 "handle"]]`) until step 5's session environment holds schemas, as
§2.2's table provides. The test file itself turns green on the step-7 probe
pair; this receipt is the session-level answer the fast loop can give.

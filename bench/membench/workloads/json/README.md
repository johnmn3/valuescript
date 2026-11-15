# json — Track 2, parse + canonical re-serialize (own design)

The kostya set's JSON row: a deterministic document, parsed
into a DOM, aggregated, and re-serialized canonically. The
round trip must be byte-exact — that is what makes the row a
correctness gate rather than a parsing demo.

## Input

One generator (`gen.c`, xorshift32 stream seed `0x12345678`)
emits an array of N records — 
`{"id":I,"name":"S","tags":[...],"score":D.DDD,"active":B,"meta":{"a":I,"b":"C"}}`
— names/tags from a fixed syllable set (no characters needing
JSON escapes), scores as integer thousandths at 3 decimals. The
generator prints the aggregates every port must reproduce.
Verification input: N=20000 (`input_fnv a646c32ab8e8c0ef`,
sha256 `6a5cb9d87396a75c343c019aadb497b0650d002374ebf173b46c2cfd74a15473`).

## The canonical rule

Ports build an **ordered DOM**: object key order preserved,
and numbers keep their **source literal text** (re-emitted
verbatim; the parsed double is used only for the score sum).
Output lines: `count`, `sum_ids`, `sum_scores` (%.3f),
`name_chars`, `roundtrip_fnv`, `input_fnv` — the two FNVs must
be equal, and equal to the generator's.

**Platform fact this row records:** Node's `JSON.parse` cannot
serve here — it destroys number literals (`42.000` and `42`
become the same double), so a byte-exact re-serialization from
its output is impossible. The Node port therefore hand-rolls
the same DOM parser as the other columns (its first version
used `JSON.parse` + a `toFixed(3)` rule and failed exactly on
trailing-zero scores).

## Verification (N=20000)

C (hand-rolled parser, the row's reference), Rust, Go, Java,
Node, Clojure: **all MATCH** the generator's aggregates with
byte-exact round trips (`roundtrip_fnv == input_fnv ==
a646c32ab8e8c0ef`).

## VS cell — verified, with two findings

**Verified (erratum-corrected, disk-checked):** byte-exact
MATCH at **N=2000** — wasmtime (both builds of the port) and
Node. At N=10000 the hoisted build slab-OOMs on wasmtime
("building a vector") and produced no output on Node inside
600 s; at the row's headline N=20000 both builds slab-OOM.
Those cells belong to the pilot's server window, with VS
taken at its verified N=2000 — the same disposition family as
the brainfuck and sawtooth rows. (An earlier revision of this
README claimed N=10000 matches on both hosts from interim
run-delivery texts; the output files on disk contradict them
— 0 bytes — and the claim is retracted in STATUS's erratum.)

Two findings came out of this cell, both recorded for the
register:

1. **A real port bug, found by tiny-input bisection.** In a
   compiled program `(nth s i)` returns a `java.lang.Character`;
   `(set "0123…")` therefore holds Characters while a
   `(str (nth …))` probe is a String, so the parser's
   number-scan `contains?` never fired and every number
   literal scanned as empty (downstream symptom: vs.core's
   `parse-double` throwing "No matching clause: 9"). The port
   now uses a set of string literals (probed semantics,
   2026-10-25: `(str (nth s i))` is the correct normalization;
   `case`/`=` against string constants then behave).
2. **Per-character set literals are rebuilt per call** in
   compiled programs: the first N=10000 run died in the slab
   "building a set". The port hoists its two constant sets to
   top-level defs; the hoisted build still slab-OOMs at
   N=10000 (the DOM itself is the larger term), so the
   hoisting stands as hygiene, not as a cure. Also: `vs
   compile` of this file writes a complete, runnable wasm and
   then hangs in a post-write phase — it never exited on nine
   attempts (280–1500 s budgets, three driver shapes); the
   defs alone compile cleanly in ~30 s. The verified wasm is
   the one the compiler wrote before hanging. Filed as a
   compiler finding with the bisection evidence in STATUS.

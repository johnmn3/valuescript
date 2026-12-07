# Wave 8 — VS within 1× of JVM Clojure and node: the scoping

Perf-C, 2026-11-30. John, in chat: _"I want VS to be within 1x of JVM and node by wave 8. Scope that out now. Find the
obvious bottlenecks and do a deep dive analysis and don't come back until you have a plan to beat jvm and node."_

Every number here was measured on 2026-11-30 on the session box `vm` (4 cores Intel Xeon 2.10 GHz, 15 GB, wasmtime
45.0.1, JDK 21.0.13, Clojure 1.12.0, node v24.22.3), integration's shipped pair `f7a16406d0478f27`, the wasmtime leg,
one worker unless said. Receipts: `bench/perfc/runs-2026-11-30/w8-*.txt`; probes `test/perf/scoreboard/prim_rows.clj`,
`loop_floor_rows.vs`, `vec_rows.vs`, `vec_read_rows.vs`. Nothing below is an estimate of time; where a gain is
stated it is a measured gap between two arms, and where it is not yet measurable it says so.

## 0. The governing design (John, 2026-11-30, verbatim) — read before any P

> "We should strive for zero boxing for any numbers. We're an immutable language and we know all value types up front." (10:40 AM ET)

> "Shouldn't our view deftype variant allow for a no-boxing world for all types? As long as we have the source types and
> the target types, with our views we should be able to use transducers and cursors to achieve goose-like, allocationless,
> optimal hydration of values by their target type rather than intermediates and boxes. And because we're immutable we
> should be able to do that pervasively." (~10:45 AM ET)

The mechanism is the design of record, `docs/binary-native.md` §5.2 (THE VIEW: deftype's third construction, schema +
offset over bytes that already exist, no owned memory; destination-passing; fused transducer runs). §5.2 scoped it to the
IO and disk tier. These rulings make it the rule for EVERY transfer, in memory too:

- **A value is read from its source bytes straight into the type its consumer wants.** In a frame that is a wasm local
  (i64, f64, or a handle to a value that already exists). Across a call it is a typed parameter or result. In a
  structure it is the parent's own bytes, read by a cursor. No number is a block of its own; no aggregate is built
  between a producer and a consumer the compiler can both see.
- **A value is BUILT only where it must be stored** (an atom, a collection that escapes), once, into its destination.
- **Immutability is what makes it pervasive**: bytes that never change cannot be observed changing, so the only condition
  on a view is lifetime — §5.2's root rule, checked by the analyzer; where it cannot be proven, one copy at the boundary.
- **Refused**: a per-thread stack that holds values (an arena); a tagged-immediate handle (a third integer
  representation). A builder's scratch only under rule 12's four conditions.

> **SUPERSEDED IN PART — John, 2026-12-06 7:13 PM ET (relayed to eve-release, ESC lane):** the arena IS allowed. The
> zero-heap ruling (`specs/fold-fix/zeroheap/PROGRESS-zh.md`, recorded in 5a3e2909ca: "the arena is allowed under this
> project, fully thread-local unless made thread-safe explicitly") governs over the "Refused: … an arena" bullet above.
> Scope of what is authorized: a PER-THREAD data stack for temporaries the analyzer's escape analysis (ESC, analyzer.vs
> THE FORM'S ESCAPE AND DESTINATION ANALYSIS) proves do not escape, freed at scope close (P4-scopes.md §3, half (b) —
> its §4 question is answered yes). Anything that escapes (a counted store, an atom write, a frame-slot store, a keeper,
> a capture, a post to another thread) is promoted first or never placed there; an arena temporary that escapes must
> never be freed under it. The tagged-immediate refusal is not touched by this ruling.

What it changes below: **P3** is no longer "widen the immediate" — it is (1) a census of where a number becomes a block,
(2) every producer closed that needs no layout change, (3) the change list for typed slots in stored structures.
**P4** is the view between calls (agent P4b: aggregates replaced by typed locals in the frame, then destination-passing
across a call). **P2** is the cursor read by element kind (agent P2: long and double arrays first, then the vector leaf).
**P1**'s record read is a schema read at a fixed offset. P5 is unchanged.

### 0.1 THE PIVOT (John, 2026-11-30 ~11:32 AM ET, verbatim): full unboxing, for all types

> "Yeah, pivot our deftype view type plans to attempt full unboxing, like julia does for numbers, but for all types."

Julia's numeric model is five rules. Each is restated here for every VS type; a unit below owns each.

| Julia | VS, for every type | today (measured or read) |
| --- | --- | --- |
| 1. A value of a concrete immutable type is its bits: no header, no identity | Every VS value is immutable, so every value of a KNOWN type qualifies: long, double, boolean, char, keyword, a deftype / defrecord, a literal-shaped vector (a tuple), a keyword-keyed map literal (a named tuple), a string or binary (a run: address + length) | only a long below 65,536 is its bits; every other number is a block; a record is a hash map (`rt-kvmap-own`) |
| 2. Two unboxed forms: in registers, or inline in the parent | IN FLIGHT: the fields as wasm locals; across a call, flattened parameters and multi-value results. AT REST: bytes inline in the parent (a struct field, a typed leaf's cell, a file window), reached as a VIEW = schema + base + offset. deftype's third construction is the at-rest form of EVERY type, no longer the IO tier's alone | the view is scoped to IO / disk (binary-native §5.2); in flight only the rung's long / double locals (jit_wasm.vs `w5-*`) |
| 3. Code is specialized per concrete type tuple | ONE TYPE TABLE shared by every pass (scalar kinds, tuple shapes, deftype schemas, typed vectors, T-or-nil), widening the rung's two kinds. A defn gets an instance per signature its callers prove, beside its generic entry | each pass has its own notion: the rung's slot valtypes, F1's kinds, P4b's `dvw_*` literal shapes |
| 4. Containers carry their element type; small unions inline with a tag | the FLAT variant carries it: a flat value holds its elements inline and typed (FORMAT-V1's columns; a typed array is the numeric case), T-or-nil a tag beside the payload. The PERSISTENT type's layout does not change (ruling below). An intermediate that must exist is a flat value | a persistent leaf slot is a handle, and stays one; typed arrays exist (long-array, double-array) |
| 5. A box only at `Any` | the PERSISTENT value is built only where a value is stored — an atom, or a persistent structure that escapes — or reaches code the compiler cannot see: once, into its destination | the block is built at every construction |

Where VS is NOT Julia, and what it costs — stated so no unit assumes it away:
- Julia compiles at run time, when it holds the concrete types. VS compiles ahead, by form, into records. So an instance exists only for
  a signature a call site PROVES at compile time; every other call takes the generic entry. Redefinition (the session, `:redef`) must
  retire instances with their form — the by-form build already recompiles callers built against an edited form.
- Vars, `apply`, protocols extended later and multimethods are dynamic: they call the generic entry. The cost there is one build at the
  boundary, never a wrong answer.
- **THE THREE TYPES, each with its job (John, 2026-11-30 11:42 AM ET, verbatim — a CORRECTION of this section's first draft, which
  proposed typed leaves inside the persistent vector):** "No, we're not doing that. But our flat type deftype variant does do
  that. So over the wire or on disk, we'll be dealing with flat values that can have those properties. But not their persistent
  types. That's the point of the 3 types. If we need intermediate representations, we can use flat ones."
  So: the PERSISTENT type keeps its layout, its sharing and its content address — no unit touches it. The FLAT variant is where
  elements sit inline and typed: on the wire, on disk, and as the intermediate representation between stages when one must exist.
  The VIEW reads either in place. In flight a value is locals. Nothing in this plan changes a stored byte of a persistent value.
- Clojure operations whose result type depends on VALUES, not types (integer `/`, overflow) break rule 3 wherever they occur. NOT YET
  VERIFIED on VS which exist; the type-table unit lists them first.
- This is an ATTEMPT (John's word). Each unit starts with its hand gate — the shape written by hand, measured — and is graded against
  it. A unit whose hand gate does not move its row is reported as such and dropped.

The units (same five agents, re-pointed; no unit is new work relabeled — each names the rows it must move, VS ns / VS÷JVM from
`test/perf/scoreboard/scoreboard.vs`'s smoke run of 11:13 AM ET, shipped pair, one process, loaded box):

| unit | owner | what | rows it must move | basis already measured |
| --- | --- | --- | --- | --- |
| U1 the type table | P3 | one table of concrete layouts in the emitter; the rung's slot typing reads it; long / double first (no number is a block), then tuple, named tuple, deftype | double-add 12.0 / ×14.8 · closure-call 889 / ×137 · every row a boxed number crosses | no-box call rows 143 / 145 / 654 ns against 1,587 / 1,347 / 1,937 (P4); the hand shape 15 ns against 775–838 (P3) |
| U2 in the frame | P4b | an aggregate whose producer and consumers share a frame is never built (`dvw_*`, written; venue job filed 11:06 AM). Then deftype / defrecord through U1's table | alloc-vec2 2,085 / ×470 · alloc-map2 15,946 / ×3,030 · record-new 27,962 / ×3,273 | pair 1,835–2,561 ns · 2 frees → 2.3–2.6 ns · 0 by hand |
| U3 across a call | P4b | a callee returning or taking a shaped value: flattened parameters, multi-value results; a large value by destination (binary-native §5.2 item 2) | hof-call 888 / ×52 · protocol-mono 1,287 / ×285 · the vec-return probe | unknown callee 3,312–3,626 → 140–192 ns by hand |
| U4 the struct and its view | P1 | a defrecord / deftype of a known type: in flight its fields are locals; as an intermediate it is its FLAT variant; `(:a r)` reads the field in its own type through the view, over flat bytes or over the persistent type AS IT IS LAID OUT TODAY. eve.deftype's third construction (eve-first: staged on a perfc/* branch, Toby carries it; vendored eve is not forked) | record-field 3,365 / ×697 · kw-lookup 2,440 / ×398 · record-new | hand gate owed (step 1) |
| U5 typed reads and flat intermediates | P2 | after the array edge (aget / aset by one load / store): (a) a read of a persistent vector whose consumer wants a long or a double takes the number straight into the local; (b) an intermediate collection that does not escape is built as a FLAT value (inline, typed) in its destination and read through a view — never a persistent one. No persistent layout changes | aget-long 185 / ×134 · aset-long 959 / ×927 · vec-nth 1,006 / ×122 · vec-reduce 1,658 / ×312 · vec-conj 10,547 / ×124 | aget 17.9 and aset 14.4 ns by hand; loop floor 12.3; the flat-intermediate hand gate is owed |
| P5 | P5 | unchanged: seal at the crossing | map-assoc 44,529 / ×419 · vec-assoc 36,004 / ×466 | prototype; venue job filed 10:05 AM |

File ownership while the units run side by side (I merge): P3 `jit_wasm.vs` slot typing · P4b `program_runtime.vs` `dvw_*` · P1 the record
paths of `core.vs` and the staged eve.deftype change · P2 the array and leaf arms. A unit that needs another's file asks first.

## 1. Where we are

| scoreboard                                   | reference            | VS ÷ reference                                         |
| -------------------------------------------- | -------------------- | ------------------------------------------------------ |
| plb2, 4 programs, same sitting, this box     | node v24             | **×346** (nqueen ×187, matmul ×554, sudoku ×570, bedcov ×244) |
| 31 ordinary operations, one portable file    | JVM Clojure, this box | **×142** geomean (table below)                        |
| jolt, 33 rows (J, 2026-11-20)                | JVM, published M1 Max | ×660; the 10-row smoke ×213                           |
| languages (J, 11-20 / 11-21)                 | Python 3.12, published | ×5.4 / ×1.8                                         |

The recorded suite headline (×31.5, J smoke 11-21) counts six kostya rows that are plain JavaScript on node; over
the rows that run VS it is ×148. Today's sitting generated no jolt row: `bench/geomean/sitting.mjs` no longer parses
the re-padded scorecard table (a harness defect, listed for the board).

### 1.1 The operation table (VS ns · JVM ns · ratio), `prim_rows.clj`, n = 100,000 (VS) / 1,000,000 (JVM), median of 5

| at parity already                |                    | the runtime's operations        |                        |
| -------------------------------- | ------------------ | ------------------------------- | ---------------------- |
| defn call, long                  | 1.6 · 5.5 · ×0.3   | two-key map literal             | 17,628 · 4.9 · ×3,617  |
| defn call, double                | 11.3 · 13.0 · ×0.9 | record construction             | 31,627 · 10.5 · ×3,008 |
| long add in a loop               | 1.5 · 0.5 · ×3     | `aset` long-array               | 1,953 · 1.05 · ×1,858  |
| double mul-add in a loop         | 11.2 · 2.5 · ×4    | `.charAt` scan                  | 2,381 · 1.5 · ×1,581   |
| double compare                   | 12.0 · 2.5 · ×5    | multimethod call                | 27,091 · 21.6 · ×1,255 |
| double add                       | 11.5 · 0.7 · ×16   | record field read               | 3,952 · 5.6 · ×702     |
|                                  |                    | two-element vector literal      | 2,900 · 4.6 · ×631     |
|                                  |                    | list walk (first/next)          | 7,654 · 13.3 · ×576    |
|                                  |                    | protocol call (one type)        | 2,435 · 5.2 · ×467     |
|                                  |                    | vector assoc                    | 38,952 · 84.8 · ×459   |
|                                  |                    | keyword lookup, 3-key map       | 3,032 · 6.7 · ×456     |
|                                  |                    | vector conj                     | 12,819 · 32.9 · ×390   |
|                                  |                    | map assoc                       | 46,524 · 142.5 · ×326  |
|                                  |                    | `swap!` on an atom              | 7,284 · 24.2 · ×302    |
|                                  |                    | `(= k :a)`                      | 82.8 · 0.3 · ×270      |
|                                  |                    | `aget` long-array               | 324 · 1.4 · ×228       |
|                                  |                    | `get` on a 1,000-key map        | 4,012 · 29.0 · ×138    |
|                                  |                    | `nth` on a vector               | 1,058 · 8.9 · ×119     |
|                                  |                    | call through a closure          | 1,690 · 18.9 · ×89     |
|                                  |                    | `(str "k" i)`                   | 3,086 · 76.2 · ×41     |

**The finding the plan rests on: code the compiler types is already at the JVM** (a defn call on longs is 3× faster
than unhinted JVM Clojure; a typed loop is within 3×). **Everything that enters the runtime is 40–3,600× off.** The
suites sit at ×150–×660 because they are made of the right-hand column. The gap is not the backend.

## 2. Why — the mechanisms, each measured

Stack samples: `wasmtime --profile=perfmap` + gdb, 130 samples a row, kernel functions named by unique code size
against `kernel.wasm`'s names (`w8-stacks.txt`). Percentages are samples with the function on the stack.

| # | mechanism                                   | evidence                                                                                                         |
| - | ------------------------------------------- | ---------------------------------------------------------------------------------------------------------------- |
| M1 | **The scope close on every call and iteration** (`tally_scope_close` → `tally_scope_toss`, tally.vs:3651) | protocol call 60 % / 49 %; keyword lookup 29 % / 22 %. Each close finds the value's descriptor, takes a hold, tosses the scope's log, keeps into the parent, drops — atomics every time |
| M2 | **Every new node is sealed with SHA-256 at construction** (`seal_block`, hamt.vs:325, 958, 986; 29 sites in hamt.vs, 25 in eve.vs, 8 in list.vs) | map assoc: `sha256_stream_update` 32 % (named exactly, beside `sha256_stream_final`), and a 123-byte function matching `seal_block` (one of two candidates of that size) 43 %; record construction: the SHA-256 compression 18 %. An empty map's root is a 576-B block |
| M3 | **Every kernel read runs inside the reader's guard** (`pm_enter` … `try-table` … `pm_leave`, program_runtime.vs `kk_vnth`) | 135–150 ns a read whatever is read: `nth` 148–207, `aget` on a long-array 137, against a 1 ns raw load **CORRECTED 2026-11-30 10:45 AM ET (agent P2, `perfc/p2-raw-reads` @ 5bdadf0fa5): the guard is NOT the array-read cost.** `aget` on a long-array is ~930 ns because the emitter's raw-read arm leaves out kind 4 (long) and calls the row (17.9 ns by hand); `aset` with an inline `rem` index is 2,301 ns because the inline arms refuse a computed index (14.4 ns by hand). The rows' loop floor is 12.3 ns, so no bar below it. The direction of my error: I charged a design cost (the guard) for what are two emitter gaps. |
| M4 | **A number from 65,536 up is an allocated block; so is every double outside a typed loop** (`k7nthv`: "a raw sub-64K scalar", INT32, FLOAT64) | passing a long ≥ 65,536 to a core fn 312 ns and 1 allocation; untyped `(+ acc x)` 615 ns and 0.9 allocations against 0.9 ns typed |
| M5 | **Generic paths where the JVM has one load or one compare** | `(= k :a)` 83 ns (a call); `(:b m)` → `prog--get--2` → `-c2-get3` → `values-equal` 23 %; a record is a hash map built by `rt-kvmap-own` (58 % of its construction); a protocol call is a table call + a closure invoke (≈ 22 % each) |
| M6 | **A number from Java interop leaves the fast path** | a loop bound from `Long/parseLong` / `Integer/parseInt` costs 186–194 ns and 0.34 allocations an iteration against 1.4 ns and 0 from `parse-long` — same printed type, `=` true. 58 jolt benches parse their size with `Integer/parseInt` |
| M7 | **The parallel lowering boxed every fused reduce** (fixed: integration c5f6bec8e1, unit 1) | 1,529 → 11.5 ns an element at one worker, 1,842 → 11.6 at four |
| M8 | **Allocation is page-expensive and state-dependent** | `alloc_page_for_thread`, `try_adopt_page`, `region_hold_add` and the page-CID SHA (alloc.vs:1292) in the samples; record construction read 82,709 ns in one process and 31,627 in another — not attributed |

M1–M5 are not defects. They are the memory model and the identity model doing, on every operation, work that the
JVM does at a safepoint or never. That is why this is a wave and not a list of fixes.

## 3. The plan

Parity needs the right-hand column of §1.1 to cost what the left-hand column costs. Five moves, in dependency
order; each names its layer (the harmony: eve first where every eve user gains, vs.base for what only VS needs, the
compiler for what only emission can do), its measured basis, its bar, and the decision it needs.

**P0 — the scoreboard (first, days of nobody's waiting).** `prim_rows.clj` on VS and the JVM and the four plb2
programs on VS and node, same box, three processes, as one `.vs` tool that prints the two geomeans and the
per-row table; the jolt sitting repaired at its producer (the parser, or the scorecard read as data). Every unit
below states its expected rows before it starts and is graded on them. Bar: one command, two numbers, receipts.

**P1 — the defects that are not design (compiler and core, no ruling needed).**
- M6: interop numbers answer the same representation `parse-long` does. Basis: 190 → 1.4 ns on every loop bound of 58 jolt benches.
- M5a: `=` and map lookup on an interned keyword compare identity before anything else; a keyword-on-map lookup with a literal key skips `values-equal`. Basis: 83 ns and 3,032 ns against 0.3 and 6.7.
- M5b: a record is a fixed-layout struct (the struct value landed with `lane-m/vs-struct-value`); construction is one block, a field read one load. Basis: 31,627 and 3,952 ns against 10.5 and 5.6.
- M5c: a protocol call site caches (type → method) and calls direct; a multimethod caches its dispatch value. Basis: 2,435 and 27,091 ns against 5.2 and 21.6; the direct defn call already costs 1.6 ns.
- Unit 2a (the long-typed loop over a vector) and the fused-loop items already on the board.
Bar: each row above within 10× of its JVM number with M1–M4 untouched; whatever remains is M1–M4's and says so.

**P2 — reads without a guard a read (vs.base kernel + the emitter; the cursor, generalized).** Hold the collection
once at the frame, read by raw load: a leaf door for vectors (unit 2b), the data base for arrays, the slot for
structs — the shape F1's line door already has for text. Basis: 137–207 ns a read against 1 ns; all four plb2
programs are `aget`/`aset` loops (8 to 84 sites each), so this is most of the ×346 against node. Bar: `aget` /
`aset` / `nth` in a typed loop ≤ 3 ns; plb2 geomean re-measured. Decision: none if a held value's pages are
readable without the guard — that is the question step 1 of this unit answers by reading `pm_enter`'s contract,
before any build.

**P3 — numbers that are not blocks (vs.base kernel ABI + the emitter).** Two halves: (a) widen the immediate integer
from 16 bits to 31 (a tagged handle; every kernel predicate that reads "below 65,536" changes with it); (b) typed
entry points, so a long or a double crosses a defn boundary in a register, as the typed loop already keeps it. Basis:
615 ns and an allocation an untyped add against 0.9 ns; 312 ns to pass one long ≥ 65,536; the index box on every
vector read past 65,535. Bar: `(+ acc (nth v i))` and a boxed-long call ≤ 5 ns, 0 allocations. **Decision (John):
(a) is a change of the value representation across the kernel.** It can be scoped down to (b) alone, which buys the
typed cases and leaves untyped arithmetic at today's cost.

**P4 — scopes that cost nothing when they hold nothing, and a bump when they do (eve's memory model; the Goose
half ZH did not build).** (a) The analyzer already skips the scope for a form it proves allocates nothing; with P3
most numeric bodies become that. (b) For the rest, a per-thread data stack: a scope's own temporaries are bumped and
released with one store at its close, and only the value that escapes is copied out and counted. Basis: the close is
60 % of a protocol call and 29 % of a keyword lookup; `specs/fold-fix/zeroheap/PROGRESS-zh.md` carries John's
binding semantics for it (fully thread-local by default, thread-safe only where a site says so) — re-read against
memory-model rule 12 before any design. Bar: a call that allocates nothing pays no close; a call that allocates
pays a bump and a store. **Decision (John): confirm the data stack under rule 12's four conditions.**

**P5 — seal at the crossing, not at construction (eve-first: eve's HAMT, vector and list builders).** A node is
sealed when its identity is asked for — `=` by seal, a hash, an atom's commit, the wire, the disk — not when it is
built; a transient that never leaves its frame is never sealed. Basis: SHA-256 is on the stack in 32 % of a map assoc's samples and 18 % of a record
construction's; hamt.vs seals each node where it builds it (lines 325, 958, 986). Bar: `assoc` / `conj` in a loop with no SHA in the samples; `=` on two
sealed values unchanged. **Decision (John): this moves when a block gets its ExtCID.** Rule 26 (identity in the
ExtCID, state in atoms) holds at the atom boundary either way; what changes is that an unpublished intermediate has
no CID until someone needs it.

### 3.1 What the evidence says about "within 1×"

- **It is reachable in kind.** Typed code is at 0.3–4× of the JVM today on this box. The backend does not need
  replacing, and nothing in the plan depends on a faster wasm engine.
- **It is not reachable by tuning.** No row of the right-hand column gets within 10× while M1–M4 stand, because each
  costs more by itself than the whole JVM operation. P2–P5 are each a change to the kernel or to eve's model, and three
  of them need a ruling.
- **What I cannot tell you yet:** how close each row lands after P1–P5, and how long any of it takes. The first is
  measured unit by unit against P0's scoreboard; the second I have no basis for and will not invent. The honest
  shape of wave 8 is: P0 and P1 start now and move the suites by whole factors; P2 is the single largest lever on
  the node comparison; P3–P5 decide whether the JVM comparison ends near 1× or near 10×.

## 4. What I need from John

1. P3: the 31-bit immediate — yes, or typed entry points only.
2. P4: the per-thread data stack for scope-local temporaries — confirm under rule 12.
3. P5: seal at the crossing instead of at construction.
4. Which scoreboard is wave 8's bar: plb2 against node and `prim_rows` against the JVM on one box (what P0 builds),
   or the published-reference jolt sitting.

# U4 — a record in flight, as a flat intermediate, and at rest: the spec (P1, no code)

Ruling in force (John, 11:42 AM ET): a record's PERSISTENT form stays exactly as it is laid out today; intermediates
are FLAT; in flight it is its fields. Nothing here changes a stored byte. Times are US Eastern.

## 1. What a defrecord is today, end to end (read from the tree)

- **Expansion.** `macros.vs` `defrecord-core` expands to a `deftype` of KIND 1, the record. `expand-deftype-leg-kh*`
  (macros.vs) then writes:
  - `(def R (prog-h-type-def! "<ns>/R"))`;
  - a constructor `R--vs-new [a b]` = `(vs.core/rt-typed-t {:vs-type "<ns>/R" :a a :b b} 1 <word>)`;
  - `->R`, and `R--vs-new-ext` for the `(R. a b meta ext)` arity;
  - the field vector `[:a :b]` in the var registry under `" vs-record <key>"` (`prog-h-rec-fields`).
- **Where field names, order and types are known.** At macro expansion: `names`, `fkws`, and the layout hints of
  `analyzer.vs native-field-hints` (`^:int32`, `^:float64`, …). The type's WORD comes from `vs.core/rt-type-word`.
- **Why it is a map.** `-leg-slab?` gives the fixed-layout struct block to kind 2 only. A record keeps
  `rt-typed-t` of a map literal, which the analyzer builds through `rt-kvmap-own`.
  - Until Part 1 of `P1-ONESHOT-STAGING.md`, that was 3 persistent assocs: 50.9k ns and 42.3 allocations under load
    6.5–8 (`p1-oneshot-gate-*.txt`).
  - The type mark (`rt-typed-t`: `root_copy_slot` with an `rtyp` box) is 1.3 % of a construction's samples
    (`p1-maplit-stacks.txt`).
- **How a read runs.** `(:a r)` → `get` → `prog--get--2`. Since P1, the keyword door (`prog-h-kw-door?`) sends a kind-1
  map straight to the kernel's one probe: 1,190 ns on the P1 + xxh3 pair, about 700 of it the boxed add (M4) of the row
  it sits in.

## 2. At rest: unchanged

The persistent record stays the typed hash map. Part 1 makes it cheap to build: one `hm_build_entries` call, every node
sealed once. The bar is ≈ 12,500 ns, at most 17 allocations, against 25,500 today. That bar is stated, not yet
measured.

## 3. In flight: its fields as locals (the smallest change that makes a field read on a KNOWN record one load)

- **The situation today.** `(R. x y)` is an ordinary defn call. If THE INLINER takes `R--vs-new` (a defn that is
  never `^:dynamic` / `^:redef`, so a template by U3's `il_tname` rule), the site becomes
  `(rt-typed-t {:vs-type q :a x :b y} 1 w)`. P4b's in-frame view (`dvw_*`, U2) never builds a let-bound map literal
  with distinct keyword keys when every read of it is a literal-keyword `get` / keyword read / `count`. It does not
  look through `rt-typed-t`.
- **The change.** `dvw_*` treats `(rt-typed-t <literal> 1 w)` as `<literal>` for the served reads.
  - A record read only as `(:a r)` / `(get r :b)` / `(count r)` inside its frame is then never built. Its fields are
    the locals the constructor's arguments already are. `(:a r)` is the local `x`: one load, or a register.
  - Any other use builds it exactly as today: escape, `=`, `hash`, `assoc`, `instance?`, a protocol call, printing.
    That is P4b's escape rule (`P4b-call-views.md` §3, §5), unchanged.
  - The `:vs-type` key is in the literal, so a read of it is served like any other.
- **Files.** `program_runtime.vs` `dvw_*` only: one pattern, P4b's section, so it is P4b's edit or done with P4b. No
  analyzer change, if THE INLINER already takes the constructor; the step-1 hand gate checks that.
- **Hand gate before any build.** Time `(let [r (R. i 2)] (:a r))` against `(let [a i b 2] a)`, and the same with
  `(:b r)` plus a `count`. The bar is the second row's cost (a typed local, M4 aside): within 2× of `defn-call-long`.
- **What it needs from U1 (P3's type table): nothing for this step.** The constructor carries its own layout. U1's
  table is needed only when the constructor is NOT in the frame, i.e. a record that arrives as an argument (next
  section).

## 4. As a flat intermediate: the row read at a fixed offset

- **The situation today.** A record that arrives from elsewhere (an argument, a collection element) is a typed map, and
  `(:a r)` is the keyword probe. A record stream between two frames does not have to be persistent maps: the tree
  already has a flat form of typed rows. RACE-NK FLAT (core.vs `flat-map-rec`, `rt-typed-t` at core.vs:18580) reads a
  typed flat map's row whole as its record.
- **The change.** When a producer emits records into a consumer the compiler can see (a fused `map` / `reduce` / `into`
  over record-producing steps: P2's cursor, U2's view), the intermediate is a FLAT row of the record's schema. A read of
  field f is one load at that schema's offset for f, in f's own type (`int32` / `float64` / ref …, `macros.vs
  -leg-layout`'s codes and alignment). A record is built only where one escapes. The persistent typed map is the only
  form at rest or published.
- **What it needs from U1 (P3's type table).** For a record type, by its qualified name: the field order, each field's
  layout code (the same signature `-leg-layout` hashes: `"<qname>|<f>:<code>|…"`), the type word, and whether the type
  is kind 1 (map semantics: extra keys ride the extmap) or kind 2. The flat row's offsets are computed from that, never
  stored in any value.
- **Extra keys.** `(assoc r :c 3)` on a flat row has no slot for `:c`, so it builds the persistent record first and
  assocs onto that. Clojure semantics hold because the persistent form is the reference.
- **eve's side.** eve.deftype's third construction (the view: schema + base + offset) is eve's code. It is staged as a
  patch for Toby on a perfc/* branch with its test, and no VS unit depends on it landing.

## 5. Order of work

1. Part 1 (the one-shot literal) lands with the next shared kernel pair.
2. §3's `dvw_*` pattern: its hand gate, then P4b's next pair.
3. §4 after U1's type table exists.

Bars, in the order the work lands:

| row | today | bar | gate |
| --- | --- | --- | --- |
| record-new | 25,500 ns | ≈ 12,500 | Part 1 |
| record-new where the record does not escape the frame | — | the cost of its argument locals | §3 |
| record-field over a flat intermediate | — | one load + M4 | §4 |

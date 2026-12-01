# P3 — numbers that are not blocks

Wave 8, unit P3, 2026-11-30 (ET). John, 10:40 AM ET, verbatim: *"We should strive for zero boxing for any numbers. We're an
immutable language and we know all value types up front."* The target is that **no number is ever a heap block**. This note
lists (1) every place a number is boxed today, (2) what knowing the types up front lets the compiler do instead, and (3)
only for what is left, the tagged-word scheme and its measured price. Nothing in (2) or (3) is built here; what P3 did build
is in the last section.

Box, in this tree: a value is an `i32` handle into the slab. `0` is nil; `1 … 65,535` is a raw integer (the slab's first
64 KiB is the header band, never a block); every other integer is an INT32 block (payload at `+16`), past i32 a LONG
block, and every Double a FLOAT64 block (`program_runtime.vs` `k7nthv` ≈ 10494 reads all three). The boxer is `cbox_i32`
(`program_runtime.vs:20840`): 0 … 4,095 a permanent constant-table box, −1,024 … −1 and 4,096 … 65,535 a permanent
wide-table box, anything else a fresh block. P4's measurement (branch `perfc/p4-scopes`, `docs/wave8-perf/P4-scopes.md`):
closing a scope that frees one boxed number costs 373–418 ns against 8–12 for an empty one — a box is paid at its birth
and again at its death.

## 1. Where a number is boxed today

Shipped pair f7a16406, wasmtime, one worker. "disasm" = `bin/vs compile --debug` + `wasm-objdump -d`, this session.

| # | site | evidence |
| - | ---- | -------- |
| B1 | **A long ≥ 65,536 passed to any call that is not inlined** (core fns included) | `(identity (+ i 70000))`: 312 ns, 1 allocation (PLAN §1.1); disasm of `bench/perfc/p3_calls.vs` `id-big`: `runtime.box-i32` before `vs.core/prog--identity` |
| B2 | **A vector index ≥ 65,536** (the index is an argument of `nth`) | `nth-only` 0.34 allocations an element over `(vec (range 100000))` = exactly the 34,464 indices ≥ 65,536 (`runs-2026-11-30/vec-par0-f6off-1.txt`) |
| B3 | **The result of untyped arithmetic** | `(+ acc x)`, `x` an untyped local: 615 ns, 0.9 allocations (same receipt, `const-add`); 775–838 ns here (`p3-dbl-tag-shipped.txt`) |
| B4 | **An element read from a collection is already a box**, so everything computed from it is B3 | F1's vector arm: 1,474 ns, 1.69 allocations an element; the same chain with the element typed by hand 539 / 0.34 (`p3-gate-1.txt`) |
| B5 | **A Double leaving a typed loop or frame** (the loop's value, a return, an argument) | disasm `bench/perfc/p3_dbl.vs` `dloop`: the exit is `runtime.box-f64` + `vs.core/num-double/1` |
| B6 | **A Double literal outside the rung** | `jit_wasm.vs:4696`: a Double is `r.bf` then `vs.core/num-double` — fixed inside loops by P3 step 2 below |
| B7 | **An argument to a closure or a fn value** (and its return) | disasm `closure-call` / `apply-f`: `runtime.box-i32` then `utility.apply-value-1`; 1,690 ns / 1,357 ns (PLAN); P4: 143 / 145 ns with no boxes against 1,587 / 1,347 |
| B8 | **Every fn's return value** | a frame answers an `i32` handle (the uni frame's result type); a numeric result ≥ 65,536 or any Double is a box at the return |
| B9 | **A number stored in a vector, map, record or atom** | the slot holds a handle (`k7nthv`'s cases); a record is a hash map (PLAN M5b); `swap!` boxes the new value |
| B10 | **An integer from the Java shims** — a second representation, not a box of its own | `Long/parseLong` / `Integer/parseInt` → `src/java/lang/Number.vs` `parse-integral` → `join64` (`Number.vs:80-84`) answers `(+ (* hi two32) lo)`. The namespace is `{:vs/lang true}`, so `analyzer.vs` `num-literal-node` (352–363; `text-chars-ns?` is false for a lang ns) compiles `(def two32 4294967296)` as the reader's own past-i32 token, not as `rt-lng-bits`, and the sum keeps that arithmetic's class even when it fits i32. **Born at `join64`'s sum** (read from source, not executed here). The perf seat's measurement: `=` and printing agree, `vs.core/rt-int32?` does not; a loop bounded by it 186–194 ns and 0.34 allocations against 1.4 and 0 |

### 1.1 The census on prim_rows' number rows, by producer

`bench/perfc/p3_census.vs` (prim_rows.clj's definitions as they are, the allocation tracker around one run after a
warm-up); receipt `runs-2026-11-30/p3-census-shipped.txt` (shipped pair, wasmtime, one worker, n = 100,000, load 2.0).
32-B blocks are the number boxes. The split by producer is **inferred** from the values, not traced: 34.5 % of `i` in
0 … 99,999 are ≥ 65,536, and an accumulator passes 65,536 within its first few hundred adds, so it is boxed ≈ 1.0 an op.

| row | 32-B blocks an op | producers (inferred) |
| --- | ----------------- | -------------------- |
| long-add, double-add, double-mul-add, double-cmp, defn-call-long, defn-call-double, aget-long | 0 | none (typed loop, or the callee inlined) |
| closure-call | 1.686 | generic-callee argument `i` 0.34 · untyped return `(+ x k)` 0.34 · the accumulator over an untyped operand 1.0 |
| hof-call | 1.686 | the same, through `apply-value-1` |
| protocol-mono | 1.686 (+ 0.345 of 128 B) | the same, through the protocol's table call |
| vec-nth | 0.996 | the accumulator over an element read boxed (B4) |
| aset-long | 0.689 | the stored value `i` boxed on its way into a long-array slot (0.34) and its read-back path; not traced further |
| atom-swap | 1.341 | `swap!`'s new value (the atom's slot) 1.0 · `+` called as a fn value with `i` 0.34 |
| vec-reduce | 1.996 | `reduce +` over a vector: element and accumulator through the generic reduce |
| lazy-map-reduce | 2.686 | `(map f1 (range n))`: the lazy seq's element, `f1`'s boxed return, the generic accumulator |

Interop answer (B10) is not on this table: prim_rows parses its size with `parse-long` on purpose.

## 2. What "types known up front" lets the compiler do instead

| site | instead | what it needs |
| ---- | ------- | ------------- |
| B1, B7, B8 (calls) | **Typed entry points.** Each defn gets a second wasm function whose parameters and result are `i64` / `f64` where its body's rung types them; a call site whose arguments the rung types calls it directly, no box either way. The boxed entry stays for `apply` and unknown callers. Today the only unboxed crossing is the inliner (`defn-call-long` 1.6 ns has no call to `f1` at all in the disasm) | the emitter's frame signature, the link's export of both entries |
| B7 (closures, fn values) | A let-bound fn literal that never escapes is inlined like an IIFE (`analyzer.vs` `iife-let-form` already does the immediate case). A fn value carries its typed entry's index and signature; the call site compares the signature (one load, one compare) and calls it typed, else the boxed entry. A HOF called with a known defn (`(apply-f f1 n)`) specializes | the closure layout, `call_indirect` by signature |
| B2, B4 (reads); B9 (stores) | **Persistent layouts do not change** (John, 11:42 AM ET). A read hydrates the element straight into its consumer's in-flight type (the edge test + load, no block — what P3's long loop does per element); an index stays an i64 into `nth` (B2 closes with typed entries into core). An intermediate that must exist is FLAT (the flat deftype variant: elements inline and typed), never a persistent collection of boxes. A store into a persistent collection, an atom or a record builds the block there, once (B9 is a legitimate boundary) | typed entries into core's readers; the flat variant for intermediates |
| B3 | Untyped arithmetic whose operands come from B1–B9 disappears with them: once elements, slots and returns are typed, the operands of `(+ acc x)` are typed | the rows above |
| B5, B6 | A Double crosses frames by typed entries (B1) and lands in typed slots (B9); a literal is a constant | step 2 below for loops; the rest is B1 / B9 |
| B10 | `join64` answers the canonical representation: an integer that fits i32 is spelled as the user namespace spells it (one representation per value — `identical?`, seals and `rt-int32?` depend on it) | an edit of `Number.vs` and its re-mint (the perf seat's two attempts did not change the answer; the cause is not established here) |

## 3. The tagged word — RULED OUT (John, 10:50 AM ET)

John, verbatim: *"Shouldn't our view deftype variant allow for a no-boxing world for all types? As long as we have the
source types and the target types, with our views we should be able to use transducers and cursors to achieve goose-like,
allocationless, optimal hydration of values by their target type rather than intermediates and boxes. And because we're
immutable we should be able to do that pervasively."* The mechanism is THE VIEW (`docs/binary-native.md` §5.2; FORMAT-V1
§3/§5 already stores every scalar inline or in a typed column): a number is a wasm local in a frame, a typed param / result
across a call, and its parent's bytes in a structure, read by a cursor straight into the type its consumer wants. A tagged
handle would be a third integer representation beside the two of B10. What follows is kept as the record of what was
measured before the ruling; it is not a proposal.

After §2, a number still meets code that cannot know its type: a heterogeneous collection (`[1 2.5 1/3]`), a map's
values, an atom shared across sites, the arguments of a protocol or multimethod with mixed impls, `apply`, values from the
wire or the disk. Under the ruling those are a slot's typed bytes in the parent, hydrated by the view; under the tag they
would have been:

- **Integers in the current `i32` handle: the 31-bit immediate.** Low bit 1 = an immediate integer `h >> 1` (−2^30 …
  2^30 − 1); low bit 0 = a block or nil. Every block is 16-aligned (`alloc.vs:675`, `:2119`), so the bit is free. Add of
  two immediates is `a + (b − 1)` with the i32 overflow test; compare is the handle compare.
- **Doubles cannot fit a 32-bit word.** Zero boxing for a Double in an untyped slot needs a 64-bit value word (NaN-boxing:
  a Double is itself, a block or a 51-bit integer lives in the NaN space). That changes every handle in the kernel from
  `i32` to `i64` — a larger change than the 31-bit immediate, and not measured here.

**What a tag changes — census at `3bfc095ecd41`** (`grep -nE '\((wasm/)?(<u|>=u|<|>=|<=|>u|>) [a-zA-Z_0-9-]+ 65536\)'`):
222 kernel tests of "a raw scalar" (236 comparisons less 14 Unicode code-point tests): `program_runtime.vs` 174,
`boot.vs` 23, `eve_core.vs` 18, `vars.vs` 2, `numtower.vs` 2, `mesh.vs` 1, `node_shapes.vs` 1, `runtime.vs` 1; the
other ~209 of the kernel's 445 `65536` lines are page arithmetic and stay. Compiler: `jit_wasm.vs` 108 lines,
`wasm/backend.vs` 24, `core.vs` 8 (page arithmetic mixed in). What breaks: every collection's seal over integers changes
(stored domains, mmap files, the broker's roots need a migration or a CID version); header-band uses of small handles that
are not numbers (`eve_core.vs` ≈ 411 a gap-site index, `program_runtime.vs:106`); host embedders that decode values; a
kernel rebuild and every record re-minted.

**Measured price, hand shape** (`bench/perfc/p3_tag.vs`; receipt `runs-2026-11-30/p3-dbl-tag-shipped.txt`; shipped pair,
wasmtime, one worker, n = 1,000,000, 3 runs, load 1.2–2.7): an untyped `(+ acc x)`

| row | ns an add |
| --- | --------- |
| today (acc past 65,536 after 9,363 adds) | 838 · 775 · 781 |
| the 31-bit tagged path by hand (both tags tested, untag, add, range check, the slow arm present and untaken) | 16.3 · 15.0 · 15.5 |

About ×50, and still ×10 the typed loop's 1.5 ns: a typed slot costs nothing, a tag costs tests on every operation.

## 4. Store into a collection — WITHDRAWN (John, 11:42 AM ET)

John, verbatim: *"No, we're not doing that. But our flat type deftype variant does do that. So over the wire or on disk,
we'll be dealing with flat values that can have those properties. But not their persistent types. That's the point of the
3 types. If we need intermediate representations, we can use flat ones."* No persistent layout changes, ever. A number
stored into a persistent collection, an atom or a record is a boundary where its block is legitimately built (B9). What is
not legitimate is a block for a number that is only passed, returned, captured, accumulated or held in an intermediate —
B1–B8 and B10.

## 5. U1 — THE TYPE TABLE (spec; PLAN §0.1, John ~11:32 AM ET: "full unboxing, like julia does for numbers, but for all types")

Not built past this page. Every later unit (P4b's frame pass, the call instances, P1's struct read, P2's typed leaves)
consumes it, so its shape comes first.

### 5.1 Item 1 — operations whose result TYPE depends on VALUES (measured)

`bench/perfc/p3_valdep.clj`, operands read from a vector by index so nothing folds at compile time; receipts
`runs-2026-11-30/p3-valdep-jvm.txt` (Clojure 1.12.0 / JDK 21) and `p3-valdep-vs.txt` (shipped pair f7a16406). VS answers
what the JVM answers on 29 of 30 rows.

| operation | answers | consequence for a specialized instance |
| --------- | ------- | -------------------------------------- |
| `/` of two integers | Long when it divides (`(/ 4 2)` 2), else Ratio (`1/2`, `3/2`) | the result is `Long ∪ Ratio`: a two-member union with a tag, or Any |
| Ratio `+ - *` | BigInt when the result is whole (`(+ 1/2 1/2)` `1N`, `(* 1/2 2)` `1N`), else Ratio | Any (both members are blocks) |
| `max` / `min` of a long and a double | the winning operand, its own type (`(max 1 2.0)` 2.0, `(max 7 2.0)` 7, `(min 1 2.0)` 1) | `Long ∪ Double` with a tag; of two longs or two doubles, the type |
| `parse-long`, `first`, `get`, `nth` with default, `some`, … | the value or nil | T-or-nil: a tag beside the payload (Julia's small union) |
| long `+ - * inc dec`, unary `-` | Long, or THROWS on overflow (both sides) | type-stable: a long stays a long; the overflow path is a throw, not a widening |
| `quot`, `rem`, `mod` | Long of longs, Double if either operand is a Double | determined by types |
| `(/ 1.0 0)` — see item (b) below | the JVM depends on the FORM: literal or local operands `##Inf` (the primitive `divide(double,long)`), boxed operands throw (`divide(Object,Object)`'s zero check — even `1.0 / 0.0`); VS answers `##Inf` in all seven forms | VS matches the JVM's primitive path; it differs only where the JVM's operands are boxed |

**Item (b), pinned** (`bench/perfc/p3_div.clj`; receipts `p3-div-jvm.txt`, `p3-div-vs.txt` on integration's shipped pair
be0250104688): `(/ 1.0 0)`, `(let [a 1.0 b 0] (/ a b))`, `(/ 1.0 0.0)`, `(/ 1 0.0)` — JVM `##Inf` · VS `##Inf`; the same
three divisions over operands read from a vector — JVM `THROWS ArithmeticException` · VS `##Inf`. Not called a defect
here: which answer VS owes for a boxed double divided by zero is a decision for the numeric tower, not P3.
**Correction (re-derived):** the probe also tripped on P3's probe pair 3c6bea14 (`RUN-TRIP … vs.interop/type-of`). It is
not P3's change: `(type "a")` and `(type :k)` trip the same way on that pair and answer on the shipped pair — the bare probe
pair does not resolve `type`'s host callee (`TRIP!vs.core/host-type-of` where the shipped pair links `vs.core/vs-type-of`).
Discriminator: a form with no number in it.

One more, VS's own: an integer has more than one REPRESENTATION by value (raw below 65,536, INT32, LONG past i32 — and the
Java shims' sum, B10). Same type, so it does not break specialization; it breaks `identical?` and the seal, and the table
must name ONE at-rest form per value.

### 5.2 The table

One entry per concrete type; every pass reads it instead of its own notion (the rung's two class codes `0xF2` / `0xF3`,
used at 134 lines of `jit_wasm.vs` and 59 of `wasm/backend.vs`; F1's kinds; P4b's `dvw_*` shapes).

```
{:id       <small int; 0xF2 long and 0xF3 double keep their codes, so today's rung reads the table unchanged>
 ;; THREE representations per type (John, 11:42 AM ET): in flight, flat, persistent
 :name     long | double | boolean | char | keyword | nil-or <T> | union [<T> <U>] | tuple [<T>…] | named {<kw> <T>…}
           | struct <ns/Name> | run (string / binary) | any
 :in-flight [<wasm valtype>…]          ;; IN FLIGHT: the locals / params / results it occupies, in order
 :flat      [[<offset> <width> <kind>]…] ;; FLAT: elements / fields inline and typed — the wire, the disk, and any
                                        ;; intermediate that must exist (the flat deftype variant; read by a view)
 :persistent <the block kind as laid out today — untouched; built only where a value is stored>
 :tag      nil | <i32 local index in :in-flight> ;; a union's or a nil-or's discriminant
 :box      <in flight -> persistent: built at a store or an Any boundary, once, into its destination>
 :unbox    <persistent -> in flight: the edge test and read, e.g. $i32p for long>
 :view     <flat -> in flight: the cursor read at an offset, no block>
 :eq       <value equality on :in-flight, so = never needs the box>}
```

| type | in flight | flat | persistent today / `:unbox` test (from Any) |
| ---- | ------- | ---------- | ----------------------- |
| long | `[i64]` | 8 B | `$i32p` raw / INT32, else LONG's type key (`w5-emit-guard-test-one` + the LONG arm) |
| double | `[f64]` | 8 B | FLOAT64 type key |
| boolean | `[i32]` 0/1 | 1 B | the BOOL blocks' CID words (`w5-emit-test-generic`'s decode) |
| char | `[i32]` code point | 4 B | the char block's type key |
| keyword | `[i32]` interned leaf | 4 B (the leaf's offset; interned, so identity is equality) | the keyword type key |
| nil-or T | `[i32 tag] ++ T.flat` | 1 B tag + T | `0` → nil, else T's test |
| union [T U] | `[i32 tag] ++ T.flat ++ U.flat` (shared where valtypes agree) | tag + max | T's test, then U's |
| tuple [T…] (a literal-shaped vector) | concat of each `T.flat` | each `T.at-rest` packed | count + each element's test |
| named {:k T…} (a keyword-keyed map literal) | concat in key order as written | packed in that order | the key set + each value's test |
| struct (deftype / defrecord) | concat of field types in declaration order; a record's extension map is one `any` | the field offsets of the struct value | the type id |
| run (string / binary) | `[i32 addr, i32 len]` | the bytes where they lie (a view; lifetime by §5.2 of binary-native) | STRING_LEAF type key |
| any | `[i32]` handle | 4 B handle | — |

Joins (an `if`, a loop's recur feeds, a call's arguments at one parameter): equal types join to themselves; long ⊔ double
is double only where the rung already folds it (arithmetic, `w5-rung-fold-mt`), elsewhere `union [long double]`; nil ⊔ T is
nil-or T; anything else is any. A loop variable takes the join of its init and every feed (`w5-loop-mts` today).

Item order for the build (each a hand gate first): (a) long and double complete — every B-row producer of §1 that needs no
layout change closed: typed defn instances `[flat params] → [flat results]` beside the generic entry, called where the
site proves the signature; a non-escaping let-bound fn literal inlined; the fn value's typed entry for closures and HOFs;
`join64`'s answer canonical (B10). (b) boolean / char / keyword. (c) tuple, named tuple. (d) struct schemas (with P1).

## Item (a): who owns the vector chain's remaining cost

Measured on P3's probe pair 3c6bea14 (`p3-pair3-rows.txt`, n = 100,000, 5 runs, load 6–7):

- The hand two-loop shape is 538 ns, 0.34 allocations an element. That is the same as on the shipped pair (539), so the
  inline int edge test removed nothing measurable: the `int?` call was not the cost.
- The remaining ~500 ns is the guarded `nth` read (PLAN M3; `nth-only` 498 ns in `vec-par0-f6off-1.txt`). That read
  belongs to **P2's typed read**, which now also owns `-f1-arm2`.
- The 0.34 allocations are the index ≥ 65,536 boxed into `nth` (B2). That is **P3's**: a typed entry into core's readers
  (U1 (a)).
- The unhinted `(reduce + 0 (map (fn [x] (+ x 3)) v))` stays at 2,795 ns and 3.03 allocations an element on the default
  switches. That is more than the plain loop's 1.69, so on the default switches this site does not take F1's indexed
  arm; the long loop never runs there. Which lowering takes it (PAR's or another) is not traced here. That belongs to the
  loop's owner, P2, at composition.

## What P3 built (the typed half; branch `perfc/p3-numbers`)

1. **The long loop of F1's indexed arm** (`macros.vs` `-f1-arm2`, `-f1-lb-self`): where F is a numeric reducer, the site
   runs on longs while the elements are ints and hands its state to today's loop at the first that is not. Hand gate
   1,474 → 539 ns, 1.69 → 0.34 allocations an element (the 0.34 is B2, the index box).
2. **The int edge in a test** (`jit_wasm.vs` `w5-emit-int-edge-test`, `wasm/backend.vs` `d-int-edge-test`): `(int? x)` of
   a boxed local reads `$i32p` inline instead of calling `num-int?`.
3. **Double literals in the scope decision** (`jit_wasm.vs` `w5-sc-lit-call?`): a loop over a Double literal opened and
   closed a scope every iteration (`SCOPE-OPEN … first-impure=call:vs.core/rt-dbl-bits`); hand gate 13.0 → 2.5 ns.

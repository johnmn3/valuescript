# Semantics: numbers' bits, transients, atoms, errors, strings and regexes

Where ValueScript's behavior is a choice between Clojure's hosts, this file states the choice and what it means for a
program. Every rule here holds in every call shape: a direct call, a fn value, `apply`, `reduce`, `partial`.

## Which namespaces get the language's model

Two models share the compiler, and an `ns` form selects between them. A **user namespace** — any namespace whose `ns`
form carries no marker, whatever its name (`clojure.mylib`, `js.mylib`, `veil.app` included) — gets the Clojure model
(UP1 A1 and A2, the operator's 2026-10-04 rulings): `count`, `subs`, `clojure.string/index-of` and `last-index-of` read
chars, numbers are Clojure's tower (a ratio for `(/ 1 3)`, `(= 1 1.0)` false, `(str 1.0)` "1.0", `(integer? 1.0)`
false) with long arithmetic that wraps unless the program is compiled to throw ([Numbers](#numbers-the-wasm-instructions-answer-then-clojures)
below), the bit operations are 64-bit. A **language namespace** is one whose `ns`
form carries `{:vs/lang true}` in Clojure's attr-map position, after the name and the optional docstring —
`(ns vs.core {:vs/lang true})`, `(ns veil.app "doc" {:vs/lang true} (:require …))`. It keeps the model the compiler, the
toolchain, the editor, the Java and Clojure shims and the CLJS runtime's shims are written against: `count` and `subs`
in bytes, JavaScript's numbers (a division is a double, `=` compares a number with a number), the 32-bit bit operations.
The marker is the whole rule; the namespace's name decides nothing, so a user may name a namespace `clojure.mylib` or
`js.mylib` and gets Clojure's model. The CLJS dialect (`--vs-dialect "cljs"`) is a third, orthogonal choice and routes
as it always has. `test/vs/ns_marker_*_test.vs` hold the contract.

## Compile-time refusals of a user namespace

A user namespace gets Clojure's compile-time contract where JVM Clojure 1.12.0 refuses a form (measured 2026-10-14,
`clojure-1.12.0.jar` + spec.alpha 0.5.238 + core.specs.alpha 0.4.74, `java -cp … clojure.main`), with Clojure's own words and
exit code 75 (`X 2 0 <pages> <message>`):

- A multi-arity `fn` / `defn` whose arity set Clojure refuses — `Can't have 2 overloads with same arity`, `Can't have more
  than 1 variadic overload`, `Can't have fixed arity function with more params than variadic function` (a fixed arm with
  more params than the rest arm's required count, whatever order the arms are written in). The sets Clojure accepts compile
  and answer as it does: `([x & xs] …) ([a] …)`, `([a b] …) ([x y & xs] …)`, `([a b c d e f g h] …) ([a b c d e f g h & r]
  …)`. A language namespace (`{:vs/lang true}`) is not checked, and neither is a `--vs-dialect "cljs"` namespace, which keeps
  ClojureScript's contract (it warns, `:variadic-max-arity`, and its count dispatch serves the set). analyzer.vs
  `fn-arities-error`; `test/xfail/jit-backend/compile_refusals_test.vs` and `probe-arity-refusal.sh` hold the rows.
- A call whose head is the literal `nil`, `(nil 1)` — `Can't call nil`. A literal that is not callable, `(1 2)`, and a head
  that is nil at run time throw as Clojure's do (`ClassCastException`, `NullPointerException`) rather than being refused.
- A call of a var that is declared or bound by a branch that did not run — `(declare zz) (zz 1)`, a `defn` under `(when false …)`
  called before its branch ran — throws `IllegalStateException` "Attempting to call unbound fn: #'<ns>/<name>", catchable
  (THE LINK, boot.vs `$lk_unbound_fi`; `unbound_call_test.vs`).

## Redefinition: a later `def` of a name replaces the earlier one (round 6)

A user namespace's name defined twice — `(defn pf [] 1) … (defn pf [] 2)` — is Clojure's redefinition: the later def REPLACES the
earlier one for every call that RUNS after it, a call defined before the redefinition included (a call goes through the var), and a
fn value read before it stays the old fn (`(def pa-fn pa)` holds the first). JVM Clojure 1.12.0 (measured 2026-10-14): `(defn pf [] 1)
(println (pf)) (defn pf [] 2) (println (pf))` prints `1` then `2`; a multi-arity def redefined as another arity set drops the old arities
(`(pm 1)` is an ArityException). Before round 6 THE LINK resolved a call to a name by its FIRST def at that arity and the inliner keyed
a body by the first def, so the committed builder printed `1 1`. The producer is program_runtime.vs `$defindex` / `$rp_dup` (the first
pass of the def-index over the unit's reader forms, before any root is emitted, marks every name two fn defs of the unit define; the
whole-file `$premark` and its `$rp_count` did this before per-form compilation, Branch A, and are uncalled) and `$lf_top` (each such def's body
is lifted under a private per-site name, `$hb_lift`, and the def at its place binds the var when its form runs); every call of the name
goes through the var (`$rd_mark`), so no direct call binds to a def and no body of the name is inlined. A name defined once keeps the
direct call and the inliner. Two shapes keep the old first-def resolution, named: a def with a fixed arm of eight or more params (its call
through the var has no frame) and a name a unit defines as a fn and as a value. A redefinition across `eval` / `load-string` units is the
second unit's own (marks are per process). `test/xfail/jit-backend/redef_test.vs` and `redef_shapes_test.vs` hold the rows (JVM-measured);
they move to `test/vs/` once a builder carrying the port change lands.

A name the unit REDEFINES WITHOUT A SECOND DEF takes the same path. Clojure's `with-redefs` and `alter-var-root` set the var's root, and
every caller reads it, a caller compiled before included. So the def-index's first pass (THE REDEF SCAN, program_runtime.vs `$dfs_redefs`)
counts once more each name the unit hands to one of them, anywhere in the unit (inside a defn body or a deftest, before or after its def):
- a `with-redefs` binding vector's name;
- a `with-redefs-fn` map's `(var f)` key;
- `(alter-var-root #'f …)` or `(alter-var-root (var f) …)` (`#'f` reads as the same 2-list).

Its fn def then reads as defined twice: its body is lifted, and every call and value reference of the name goes through the var. A name
no def, with-redefs or alter-var-root of the unit redefines keeps the direct call. The scan's limits, named as the redefinition rule's:
- an alter-var-root or with-redefs in another `eval` / `load-string` unit is that unit's (marks are per process, under the unit stamp),
  so a caller an earlier unit compiled keeps its direct call;
- only the literal spellings of an unqualified name count: a var held in a local, `#'ns/f`, or a var `resolve` answers does not;
- the analyzer's own `(def a v)` → `alter-var-root` rewrite (a def whose init reads a local) is made after reading and is not counted.

MEASURED before the alter-var-root arm (2026-12-12, pair 95a011effe3a3f6b): `test/xfail/type-system/u2/u2_redef_test.vs`
alter-var-root-reaches-the-caller read 5050, a Long, where Clojure reads 2475.0, and `u2_typed_door_test.vs` read 1 passed, 7 failed. Both
stay in `test/xfail/` until a pair carrying the arm lands (a kernel port edit; the landing after L1). The with-redefs rows were measured in
lane D4 (2026-11-23, pair 9556c54e, JVM Clojure 1.12.0 beside it); u2_redef_test.vs with-redefs-reaches-a-redef-callee passes on 95a011ef.

A float literal — a decimal point or an exponent — is a Double whatever its integral value: `1e20` and `100000000000000000000.0` read as
the Double 1.0E20 (`(class 1e20)` is Double, `(println 1e20)` prints `1.0E20`), and an INTEGER literal past the long range is a BigInt
(`100000000000000000000` is `100000000000000000000N`), the tower's next rung — what a long does past its range (Numbers, below) is
arithmetic, not the reader. `vs -e '1e20'` threw IllegalArgumentException "Value out of range for long: 1.0E20" from the PRINTER (`scripts/eval-render.vs`
called `long` on the double), never from the reader; fixed in round 6 (`test/eval-parity/probe-float-huge.sh`).

A DECIMAL integer token past a long, without an N, was MEASURED (post-dec-bigint, the committed builder, JVM Clojure 1.12.0 the oracle) to read
from its digits already — `9223372036854775808` is `9223372036854775808N`, `-9223372036854775809` `-9223372036854775809N`, a 40-digit decimal the same
digits, `9223372036854775807` a Long, `1e20` the Double: `rt-int-token` answers a program's `read-string` the BigInt block built from the token's
digits and the compiler a BIGF whose BigInt block the analyzer emits; the double the reader computes is never the value. Pinned by
`test/vs/dec_bigint_test.vs` (6 deftests, run time and compiled literals); no reader change was needed.

A hex, radix or octal integer token follows the same rule, read from its own digits and never through a double (post-hex-bigint;
`test/vs/hex_bigint_test.vs`, every row JVM Clojure 1.12.0's): `0xffffffffffffffffN` and `0xffffffffffffffff` are both
`18446744073709551615N`, `0x7fffffffffffffff` a Long, `-0x8000000000000000` a Long, `-0x8000000000000001` `-9223372036854775809N`,
`2r` followed by 64 ones, `8r1777777777777777777777`, `36rzzzzzzzzzzzzzzzzzz` and `07777777777777777777777` BigInts. A radix token takes
no `N` suffix (`2r10N` is an error; `36rZZN` is 46643, the N being the digit 23); an underscore is no digit (`0x1_0000N` is an error).

## Reader conditionals: the platform feature is :clj

**The ruling (2026-10-11).** ValueScript's platform feature for `#?` and `#?@` is **`:clj`**, then `:default`; only a
`.cljs` file and the `#vs/dialect "cljs"` directive select `:cljs`. The operator ruled it in the port-gap analysis (G2 and
NF2, 2026-10-11, `:clj` over VSv1's `{:val :cljs :default}`). _Provenance, rule 8:_ **verbatim not recovered.** His
message is not in this repository; what is here is two commit messages that carry it, and they are not a quotation of
him: `140990bde` ("Johns ruling 2026-10-11 (port-gap-analysis): a .cljc file gets :clj reader features - Clojure reads
.cljc with the host platforms features, and VSs are :clj (prefer CLJ when easy)") and `a7864e0b2` ("reader-conditional
tests assert :clj per the ruling Oct 11").

| source                                                                                          | features, in order                                   |
| ----------------------------------------------------------------------------------------------- | ---------------------------------------------------- |
| a `.vs`, `.clj` or `.cljc` file (the file's dialect, default `clj`)                             | `:clj`, `:default`                                   |
| a `.cljs` file, or a file under a `VS_CLJS_ROOTS` directory, or one headed `#vs/dialect "cljs"` | `:cljs`, `:default`                                  |
| a run-time `read` / `read-string` with `:read-cond :allow`                                      | `:clj`, then the call's `:features`, then `:default` |

A `.cljc` file is `:clj` wherever it lies (the extension wins over the `VS_CLJS_ROOTS` directory rule). A file under a
`VS_CLJ_ROOTS` directory is `:clj` even beneath a `VS_CLJS_ROOTS` one. The compile-time read is `vs.reader`
(`rc-feature?`); the kernel reader (`kernel/wasm/reader.vs`, `reader_feature_matches`) follows the same order.
Pinned by `test/vs/reader_conditional_test.vs` (T2.1-T2.4) and the runner's NF2 case.

## Deftype fields: mutability and visibility

A `deftype` field marked `^:mutable`, `^:volatile-mutable` or `^:unsynchronized-mutable` is **held in a cell**: `(set! f v)` in
a method body writes the cell, persists on the instance and is read by every later method call. All three spellings are
accepted: the second and third are Clojure's (the `deftype` docstring: "Fields can be qualified with the metadata
:volatile-mutable true or :unsynchronized-mutable true, at which point (set! afield aval) will be supported in method
bodies"); `^:mutable` is ClojureScript's and VSv1's (`src/vs/analyzer.js:2990-3022@1b37d45e`), and is kept. A `defrecord`'s
fields keep value semantics: a mutable mark on a record field is ignored.

- **Representation.** The cell is the kernel's volatile block, marked as a field cell by one entry of its aux meta map
  (`vs.core/prog-h-field-cell`). `volatile?` and `deref` see an ordinary volatile; the mark is what tells a field cell from a
  volatile a program stores in a field of its own (`(deftype T [v])` over `(volatile! 1)`: `(.-v t)` is that volatile, never
  its value). The instance stays the immutable map the constructor builds (`{:vs-type "<ns>/<T>" :f <cell> …}`); the cell is
  what is mutated. Two instances never share a cell.
- **Visibility: ClojureScript's and VSv1's, not Clojure's.** In Clojure a mutable field is private (`(.-a t)` from outside
  throws `IllegalArgumentException: No matching field found: a`). Here it is public, as in ClojureScript and VSv1
  (`runtime.js:6570-6578@1b37d45e` per-field getter and setter, `deftype_test.js:124-137`): `(.-f inst)` answers the field's
  current value and `(set! (.-f inst) v)` writes it and answers `v`, from anywhere. No ruling exists on this point;
  the port's reference is VSv1.
- **Refusal.** `set!` of a field that has no cell throws `IllegalArgumentException "Cannot set! immutable field <f> of
  <ns>/<T>"` (VSv1's `/immutable/` shape, Clojure's exception class).
- **What never shows the cell.** `(.-f inst)`; `(:f inst)` with a literal keyword, in the namespace that declares the field
  mutable; the printer (`pr-str`, `println`) of an instance. Limit, stated: `get` with a key that is not a literal keyword in
  such a namespace (`(get t k)`, `(map :a ts)`, a lookup from another namespace) is `get` of the map and answers the cell.
- **The CLJS leg** (a `.cljs` file or `#vs/dialect "cljs"`) holds the same cell. It holds a field in one when a method
  `set!`s it, marked or not: ClojureScript refuses `set!` of an unmarked field at compile time ("Cannot set! immutable
  field"); the VS CLJS leg accepts it by evidence (`cljs-mutable-fields`, `analyzer.vs`) and its tests pin that
  documented contract, not ClojureScript's refusal.

Pinned by `test/vs/mutable_deftype_test.vs`, `mutable_fields_test.vs`, `mutable_field_access_test.vs` and
`test/xfail/reader-analyzer/mutable_fields_cljs_test.cljs`.

## Deftype fields: layout hints and the fixed-layout block

A `deftype` field may carry a layout hint, `^:int32`, `^:float64`, `^:boolean` or `^:ref` (VSv1's fixed-layout field types,
`src/vs/core.js:4388@1b37d45e`, `runtime.js:6538-6610@1b37d45e`; the kernel's type codes 1 int32, 2 float64, 3 boolean, 4 ref,
`src/vs/kernel/wasm/sstruct.vs`).

- **`^:int32`** is a 32-bit slot: the constructor keeps ToInt32 of its argument (`(T. 4294967297)` reads `1`, `(T. 2147483648)`
  reads `-2147483648`); **`^:boolean`** keeps `(boolean f)`.
- **A type whose every field is hinted, and none `^:mutable`, is ONE slab block** (`macros.vs -leg-slab?`): its definition
  registers the type's shape once (`vs.core/prog-h-type-shape!`, one shape per type, the qname in the signature), its
  constructor allocates one struct block (`rt-struct-alloc`: the header only, the kernel never memsets) and writes every
  field (`rt-struct-set-mut`), and allocating N instances raises the slab census by N blocks (plus what a `^:ref` field holds),
  not by N maps' HAMT nodes. A `^:ref` field holds any value (a collection, a keyword, nil); a `^:float64` field a number (a
  non-number throws `ClassCastException`, nil `NullPointerException`).
- **A type with any un-hinted field, or any `^:mutable` one, keeps the map representation** (the typed map of the section
  above, its `^:int32` / `^:boolean` fields narrowed at construction). The two representations coexist and answer alike:
  `(.-f t)`, `(get t :f)`, `(:f t)` and a method body's bare field read the field; `(get t :vs-type)`, protocol dispatch,
  `instance?` and `satisfies?` read the type's key; `pr-str` / `str` print `{:vs-type "<ns>/<T>", :f v, …}`;
  `(set! (.-f t) v)` of a field of a block refuses (`IllegalArgumentException "Cannot set! immutable field <f> of
  <ns>/<T>"`: a block's fields are immutable). The block is no map: `map?` false, `coll?` false.
- **Equality.** A block is a VALUE (2026-11-16; the operator's ruling of 2026-11-15: "We have strong equality in VS, with
  merkle hashing everywhere"): two instances of one type with equal fields are `=`, hash alike and are one map key and
  one set member, built apart or not; an instance apart in a field, or of another type with the same fields, is apart in
  all three. A `^:float64` field compares as a number does (`0.0` equals `-0.0`, a NaN equals nothing), a reference
  field by `=`. Its digest covers the type's qualified name, its layout and its fields
  (`docs/extcid-v3-format.md` §2.6, "A struct"), so a collection holding an instance seals, keys and diffs by the
  instance's content. Clojure's deftype compares by `Object.equals` (identity) unless it declares `equals`; a declared
  `equals` / `hashCode` is not consulted by `=` inside the runtime yet (register #39,
  `test/vs/deftype_equals_test.vs`). The map representation — a type with a `^:mutable` field, whose cell is state —
  still compares by identity. An instance has no wire form: `vs.tier/write-pages`, `vs.merkle/block-pages` and
  `vs.net.walk` refuse it by name.
- **Limits, stated.** A block is read by `get` / `.-f` / the printer and held by the instance functions above; a function that
  reads a deftype instance as a map entry-wise (`seq`, `keys`, `count`, `meta`, `with-meta`, `assoc`) is not taught the block
  (Clojure refuses all of them on a deftype instance). The readers a program always links reach a block's code through three
  hook vars (`" vs-struct-get"`, `" vs-struct-type"`, `" vs-struct-print"`) that `prog-h-type-shape!` installs, so a program
  that defines no fixed-layout type links none of it. `(class inst)` is C13's and unchanged.

Pinned by `test/vs/fixed_layout_deftype_test.vs` (C11, C12; C13 is not implemented).

## Numbers: the wasm instruction's answer, then Clojure's

In a user namespace a number operation answers by one rule, in this order (type-system unit N; John, 2026-12-11):
**where the operation is one WebAssembly instruction, the answer is that instruction's; where wasm has no answer, JVM
Clojure 1.12's; where neither has one, ClojureScript's.** A wasm trap is not an answer, so where the instruction would
trap (a division by zero, `quot` of `Long/MIN_VALUE` by -1) the answer is Clojure's. The rule holds in every call
shape: a direct call, a fn value, `apply`, `reduce`, a typed loop and an untyped one.

What the instruction answers, and where that differs from the JVM:

| | form | answer | the JVM |
| --- | --- | --- | --- |
| D1 | `(+ Long/MAX_VALUE 1)` · `(- Long/MIN_VALUE 1)` · `(* 4294967296 4294967296)` · `(inc Long/MAX_VALUE)` · `(dec Long/MIN_VALUE)` · `(- Long/MIN_VALUE)` | `Long/MIN_VALUE` · `Long/MAX_VALUE` · 0 · MIN · MAX · MIN: `i64.add` `i64.sub` `i64.mul` wrap | ArithmeticException "long overflow" |
| D2 | `(/ 1.0 0.0)` · `(/ 0.0 0.0)`, whatever holds the operands | `##Inf` · `##NaN`: `f64.div` | "Divide by zero" when the operands are boxed |
| D3 | `(long 1e19)` · `(long ##NaN)` · `(long -1.9)` | `Long/MAX_VALUE` · 0 · -1: `i64.trunc_sat_f64_s` | IllegalArgumentException "Value out of range for long: 1.0E19" for the first |
| D4 | `(int 2147483648)` · `(int 1e10)` | -2147483648 (`i32.wrap_i64`) · 2147483647 (`i32.trunc_sat_f64_s`) | ArithmeticException "integer overflow" |
| D5 | `(short 40000)` · `(byte 200)` · `(short 15000000.5)` | -25536 · -56 · -7744: the low 16 or 8 bits, sign-extended; a Double truncates saturating first | IllegalArgumentException "Value out of range for short: 40000" … |
| | `(min -0.0 0.0)` · `(max -0.0 0.0)` · `(max 1.0 ##NaN)` | -0.0 · 0.0 · `##NaN`: `f64.min` `f64.max` | 0.0 for the first with boxed operands |

D4's cast is also the operand cast of `unchecked-add-int` … `unchecked-remainder-int` (`(unchecked-multiply-int
0x1ffffffff 2)` is -2) and what `aset-int` stores; D5's is what `aset-short` and `aset-byte` store. An int PARAMETER
of a library function (`subvec`, `drop` of a vector, `nth`) is no cast the program wrote, and keeps Clojure's refusal
of a value past the range. `quot`, `rem`, the 64-bit bit operations (below), the compares and Double arithmetic are
the instructions' answers and the JVM's alike. D6: a checked operation's message is "long overflow", the JVM's; the
"integer overflow" an overflowing `+` raised before this rule is gone.

Where wasm has no instruction, Clojure's answer: `(quot 1 0)`, `(rem 1 0)` and `(/ 1 0)` throw ArithmeticException
"Divide by zero"; `(quot Long/MIN_VALUE -1)` is `Long/MIN_VALUE`; `(/ 1 3)` is the ratio 1/3 and `(/ 4 2)` the long 2;
`+'` `-'` `*'` `inc'` `dec'` promote to a BigInt; `(= 1 1.0)` is false and `(== 1 1.0)` true; a BigInt, a ratio or a
BigDecimal cast to a type it does not fit throws as Clojure's does. The checked functions throw in every program:
`clojure.math/add-exact` `subtract-exact` `multiply-exact` `increment-exact` `decrement-exact` `negate-exact` and
`Math/addExact` … `Math/negateExact` throw ArithmeticException "long overflow", `Math/toIntExact` "integer overflow".
The `unchecked-*` functions wrap in every program.

**The overflow mode.** D1 is a compile option: `--long-overflow wrap` (the default) or `--long-overflow throw`, on
`vs run`, `vs eval`, `vs -e`, `vs compile`, `vs test` and `vs bench` (before the file; after the form for `-e`).
Under `throw`, `+ - * inc dec` and unary minus on longs throw ArithmeticException "long overflow" past the range, as
JVM Clojure does — in a direct call, through a fn value, `apply`, `reduce` and `swap!` alike. Nothing else in this
section changes with the mode: the casts wrap and saturate, a division by zero throws, the checked functions throw,
`unchecked-*` wrap.

- **Its reach.** The mode is the compiled program's: its own namespaces and the libraries composed in front of it.
  The language's own namespaces (`vs.…`) and the core the program links are compiled once, in the default mode, so
  arithmetic inside a core function the program calls (`range`'s step, `count`'s sum) wraps in both modes.
- **It is the command line's, and nothing else's.** Never an environment variable, and never the program's text: no
  form, no ns metadata and no file can put itself in a mode. The front hands `throw` to the compiler as a word of its
  command line (`ovfthrow`), read once before the first form, so one compile is in one mode from its first form to its
  last. The form an early build read for this, `(--vs-long-overflow "throw")`, is a compile error that names the flag.
- **Code compiled under one mode is never served under the other**: the mode is in the compile cache's key, the
  library stream's, the records tree `vs run` keeps a program's definitions in, and in each record of a `throw`
  compile (a line `overflow throw`).
- **Asking.** `(vs.core/long-overflow-mode)` answers `:wrap` or `:throw`, the mode the calling program was compiled
  under. A test reads it to pin both answers in one file.
- **The other answer, by name.** A program compiled to wrap gets the throw from a checked function
  (`clojure.math/add-exact`); a program compiled to throw gets the wrap from `unchecked-add`.

`un_semantics_test.vs` holds the table under each mode and `un_mode_test.vs` the keys (`test/xfail/type-system/un/`
until the pair that carries them lands, then `test/vs/`).

A language namespace (marked `{:vs/lang true}`, above) keeps its own number model until the marker is removed.

### Open faults with numbers

Measured 2026-12-25 on pair `7e9b17a4afec7c58`, compiled programs beside Clojure 1.12.0. For the pair after release A's, the
first row first:

| form | ValueScript | Clojure |
| --- | --- | --- |
| `(get 1/2 0 :nf)` · `(:a 1/2 :nf)` · `(:a 1.5M :nf)`, a lookup with a not-found value on a ratio or a decimal | `nil` | `:nf` |
| `(nth 3000000000 0)`: `nth` of a number past 2^31 | the program stops: a wasm trap, "integer overflow", which no `catch` sees | UnsupportedOperationException, which a `catch` takes |
| `{1 :a 1.0 :b}`, a literal with a Long and the equal Double as keys | refused: "Duplicate key: 1" | two entries; `(hash-map 1 :a 1.0 :b)` is right in both |
| `(identical? 1 1.0)` | `true`: numbers are compared by value over the classes, as JavaScript's `===` does | `false` |

The lookup ends in `core.vs` `coll-get-rest`, whose last arm reads the value as a plain object and answers what it read, nil,
without asking whether the key was there. A long, a double and a BigInt are right (`get_door_test.vs`). `nth` of a number past
2^31 reaches `coll-node?`, which reads the number as an array (`aget1`, `uzp`).

## Bit operations

In a user namespace the bit operations are Clojure's (UP1 A2): over 64-bit longs, as the JVM's are, the same in every
call shape — a direct call, a fn value, `apply`, `reduce`, `partial`.

- **Operands.** Each operand is a long. `(bit-and 4294967295 4294967295)` is 4294967295, `(bit-or 0x80000000 1)` is
  2147483649, `(bit-shift-left 1 32)` is 4294967296.
- **Shifts.** `bit-shift-left`, `bit-shift-right` and `unsigned-bit-shift-right` take their count modulo 64:
  `(bit-shift-left 1 40)` is 1099511627776, `(bit-shift-left 1 64)` is 1, and `(unsigned-bit-shift-right -1 1)` is
  9223372036854775807.
- **Bit indexes.** `bit-test`, `bit-set`, `bit-clear` and `bit-flip` read bit `n` modulo 64 of the long:
  `(bit-set x n)` is `(bit-or x (bit-shift-left 1 n))`.
- **Arity.** `bit-and`, `bit-or`, `bit-xor` and `bit-and-not` take two or more operands, folded left; a call with
  fewer throws the arity error (`Wrong number of args (1) passed to: bit-and`). `apply` takes any count.
- **Operands that are not numbers.** A Double, a ratio or another non-integer operand throws
  `IllegalArgumentException` "bit operation not supported for: class java.lang.Double" (`(bit-and 1.5 1)`), a nil
  operand `NullPointerException`, in every call shape.

`test/vs/bit_ops_test.vs` holds this contract.

A language namespace (marked `{:vs/lang true}`, above) keeps ClojureScript's bit operations over its number model, a
number an IEEE-754 double carried as a 32-bit integer when it is one (`src/vs/jit/wasm_numtype.vs`): each operand is
read as its 32-bit word, ToInt32 — a fraction truncates toward zero, then the value wraps modulo 2³² — and the result
is the word read as a signed 32-bit integer. A shift's count and a bit index are taken modulo 32: `(bit-shift-left 1 40)`
answers 256, `(bit-and 4294967295 4294967295)` answers -1, `(unsigned-bit-shift-right -1 30)` answers 3. The compiler's
own hashing and LEB128 encoding are written against these operations. There a direct call's operands are read inline and
are not checked; a call through a fn value, `apply` or `reduce` throws `bit operation not supported for: <type>`.
`ns_marker_opt_in_test.vs` pins the 32-bit word under the marker.

## Transients

`transient` answers a collection that is edited in place; `persistent!` turns it back into a value. A program must use
the value each `!` operation answers, as in Clojure.

| collection             | its transient                                                                                                                                                                                                                                                                                                                  | `persistent!`                                                                                                |
| ---------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------ |
| vector                 | a builder (the runtime's growable array) holding its items: `conj!` pushes, `assoc!` sets a slot (at the end, pushes), `pop!` drops the last                                                                                                                                                                                   | one vector of the items                                                                                      |
| map, set               | the collection's root, edited under the kernel's transient discipline (`src/vs/kernel/wasm/hamt.vs`: `hm_transient`, `hm_assoc_mut_off`, `hm_persistent`): `assoc!` / `conj!` write into the nodes the transient owns and copy any other, so the collection it came from is never changed; `dissoc!` / `disj!` remove in place | the same root, re-sealed: an ordinary map or set, equal to and hashed like one built with `assoc` / `conj`   |
| sorted map, sorted set | a transient of its own, as a map's or set's: edited in place under the kernel's transient discipline, carrying the collection's comparator and its key class — a key of another class throws `Cannot compare`, as the persistent write does (Clojure's sorted collections are not editable; VSv2's are)                        | the same root, re-sealed as a sorted collection: equal to, and ordered like, one built with `assoc` / `conj` |

Reads — `get`, `count`, `contains?`, a lookup with the transient as a fn or a keyword — read a transient map or set
as they read the collection. `(transient t)` of a live transient throws.

**After `persistent!`.** A map or set transient that `persistent!` has answered throws
`Transient used after persistent! call` on any further `assoc!`, `conj!`, `dissoc!`, `disj!` or `persistent!`; the
value it answered is an ordinary persistent collection. A persistent write — `assoc`, `conj`, `dissoc`, `into` — handed
a live map or set transient throws `a transient is not persistent`. A vector's builder is not marked: after
`persistent!` it stays a builder, and its later writes do not reach the vector `persistent!` answered.

**What it costs.** A transient map or set copies a node only the first time a write reaches it; a persistent write
copies the path from the root to the entry every time. `test/vs/transients_test.vs` holds the contract.

## Atoms: what a write releases

**The model is eve's** ([`memory-model.md`](memory-model.md)): the write reclaims what it superseded by VSv1's exact
walk, readers pin epochs, the free is epoch-gated, a lost CAS frees its own tree, a free forgets the blob. What follows
is what the kernel does TODAY — an escape mark, a reachability settle with a visit budget, a hold ledger — which
diverges from that model; it is the state to reconcile, not a design to extend (2026-10-17: "We need to stop
forgetting that and bolting on non-compatible solutions."). The reconciliation is now ruled (2026-10-18:
D2 and the atom-boundary rule): the escape mark, the settle and the hold ledger are deleted at the eve flip, with
nothing count-based replacing them. In the target model no mechanism makes cross-atom holding safe, because none is
needed: an atom is a contention domain, a store into it materializes foreign subtrees, and what designates another
atom's tree is a pointer-value that takes effect only through a deref under the reader's epoch pin.
[`contention-domains.md`](contention-domains.md) is that frame; read the rest of this section as the description of a
mechanism on its way out.

ValueScript has no garbage collector. An atom releases memory itself: each committed `swap!`, `reset!` or won
`compare-and-set!` releases what the old version no longer shares with the new one — the old version's own path copy,
and a big string (past 10,216 bytes, the one value kind released) it dropped (`src/vs/kernel/wasm/retire.vs`). That is
sound only for blocks no program code can still reach, so the atom keeps one ESCAPE MARK — the last version it handed
out — and never releases what the mark reaches. Everything the write protocol hands a program is marked first:

| hand-out                                                                                                                | marked                                                                                                                                                                                                                                                            |
| ----------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `deref` / `@a`, a watch's `old` and `new`, the value `reset!` and `compare-and-set!` were given, `atom`'s initial value | always                                                                                                                                                                                                                                                            |
| `swap!`'s value                                                                                                         | when a caller takes it. A `swap!` whose value is discarded — a non-final form of a `do`, a `let` / `loop` body or a fn body, and the tails of `do` / `let` / `if` / `when` / `when-not` in that position — is compiled to a statement entry that does not mark it |
| the value a validator is handed                                                                                         | always, before the validator runs (it may keep it, even a value it rejects)                                                                                                                                                                                       |
| the version a swap fn is handed, and what it answers                                                                    | when the swap fn is one the protocol does not know                                                                                                                                                                                                                |

The swap fns the protocol knows are core fns that build the new version from the old one by path copy and keep none of
it: `assoc` `assoc-in` `dissoc` `conj` `disj` `pop` `inc` `dec` `+` `-` `*` `max` `min`, and `update` / `update-in`
over one of them. Any other swap fn — a program's fn, a closure, `partial`, `merge`, `into` — may keep, store, embed or
throw the version it is handed, or answer a value the program holds, so its swap retires nothing and marks what it
writes. A `swap!` of more than four operands is the variadic fn, which does the same.

**A block lives while any atom root reaches it.** Every place a program stores a value is an atom: a var, a volatile, an
atom's meta map, a watch log (2026-10-12: "in VSv2, all 'places' are atoms"). A write into an
atom, a volatile or an atom's meta map (`swap!`, `reset!`, `compare-and-set!`, `add-watch`, `alter-meta!`), and every
write into a var — a `def`, `alter-var-root`, `with-redefs-fn`, `set!`, a `binding`'s push and pop, a var's meta, the
`with-meta` side table, all of which reach the var registry's one write (`vars.vs vr_set`) — registers the value it
publishes with the kernel's hold ledger before it is published, and releases the value it replaced after — so what a
second atom, a var or a watch log holds is not released by the atom it came from, for as long as it is held, however
many times that atom moves on; and when the last holder lets go, the blocks the first atom's writes retired are
released (once — a block is on the retired list at most once, however many atoms retire it — two epochs later at the
earliest, once no reader is pinned at or before the release). A watched atom releases like any other: the watch log is an atom. The
ledger sees maps, sets, vectors and a stored closure's captures (L04 MF1 round 3: it reaches into the capture slots); a value held only through a lazy seq, a transient, an array or
a list is held by NOTHING the ledger reads (round 4, the round-3 audit's N6: the reader's pin was withdrawn by the ruling of
2026-10-13, and the escape mark protects a value handed out, not a unit's own data; whether a collection-valued element of such a block
keeps a reference into an adopted page was not established — the leaf tried is copied) (`src/vs/kernel/wasm/retire.vs`, THE HOLD LEDGER, names what
it does not see). Two limits are stated: a READ of a var is not registered as a hold — the var registry is a table,
not yet an atom, and making it one is the C10 ruling's named remedy (L04) — so a value read from a var and kept is
not accounted by the ledger while it is kept (the contract it must meet, Decided 2026-10-13: the kept value
is the form's own data, and an overwrite publishes a new version rather than changing what a kept value reads); and
a `swap!` with a fn the protocol does not know
retires nothing (above), so the dead nodes of such a write are never reclaimed by this path. The ledger holds one entry
per atom, volatile and meta map for the life of the process (every `atom`, `volatile!`, `delay`, `future`, `promise`,
`memoize`, `ref`, `agent`, `defmulti` and `^:mutable` field is one) and grows a region at a time (about 65,500 entries
each); `js/kr.retire_ledger_stats` reads its size and whether it ever degraded.

**Big strings.** A big string a statement `swap!` of a known fn writes is the atom's own — released when a later write
drops it — only when it was made inside that swap's WRITE WINDOW, which opens before the swap's operands are evaluated,
and no store happened in the window (an atom or volatile write, a var, a transient or array write, a lazy seq's or a
delay's realization, a multimethod's table). Otherwise the version is marked: `(let [s (slurp f)] (swap! a assoc :k s)
…)` keeps `s` whole after a later `(swap! a dissoc :k)`, and so does a string a memoized fn answered.

**What it costs.** A version a program was handed is released only when a later version replaces the mark, so a loop
that takes every `swap!`'s value, or swaps with a fn the protocol does not know, keeps one path copy per write. A
statement `swap!` of a known fn releases as before. `test/vs/swap_escape_test.vs` holds the contract;
`retire_escape_test.vs` and `retire_class15_proof_test.vs` hold the release.

**What a swap, a watch and a validator promise.** (L07; `test/xfail/atoms/l07_*_test.vs` hold the contract.)
`swap!` is a compare-and-swap: each attempt reads the atom's version, applies the fn, runs the validator on that
attempt's candidate and CASes against the version it read; a lost CAS re-reads and re-applies, so every attempt
re-applies the fn and re-validates. The retries are capped at 1,000: a swap whose every attempt loses (its fn writes
the atom itself each time) applies the fn 1,001 times and throws `IllegalStateException` "swap!: CAS retry cap (1000)
exhausted" -- it never answers a number. A lost attempt's candidate is kept, not released: the fn may have built it from
blocks held anywhere, and its caller may hold the value it answered. `swap-vals!` answers the winning attempt's
`[old new]`; `reset-vals!` the version it replaced, read after the validator ran. `compare-and-set!` is one CAS, not a
compare then a write: the compare is by value (`=`), the CAS is on the version it compared, so a validator that writes
the atom during validation makes it answer false. A won CAS advances the retire epoch exactly once; a lost attempt not
at all. `set-validator!` refuses a validator the atom's current value fails (`IllegalStateException`, nothing
installed) and a non-fn (`ClassCastException`); `nil` uninstalls. A watch value is any value: each committed write
applies it as `(f key atom old new)` with four real arguments -- a plain, variadic, multi-arity or partial fn, a
`comp`, a multimethod, a bound-fn -- the atom itself as the second, in the order the keys were first added (a key added
again keeps its place; `remove-watch` then `add-watch` puts it last); one that is not callable throws after the write
has landed (a keyword or collection: `ArityException`; anything else: `ClassCastException`). `realized?` of an atom, a
ref or an agent throws `ClassCastException`.

## Volatiles: an ephemeral atom, so `vswap!` is a swap

A volatile is an atom of the runtime atom domain under its own type (operator ruling Q2, D5-62: every var, volatile,
promise, multimethod and lazy-seq cell is an ephemeral atom, and its only write is a swap or a reset on that atom).
`volatile?` and `deref` read it as before. **`vswap!` is `swap!`**: f is applied to the value read, the new value is
committed by compare-and-swap, and a lost commit re-reads and re-applies f — so concurrent `vswap!`s on worker threads
lose no update (Clojure's `vswap!` is a plain read-then-write and may; this is a deliberate difference). An f whose
first run writes its own volatile therefore loses that commit and runs again on the value it wrote (from 0, an f that
`vreset!`s 100 once and answers `(inc x)` leaves 101 after two runs, where Clojure leaves 1). **`vreset!` is `reset!`**, and a deftype field cell's `set!` is its cell's reset. A
volatile is no IRef: `add-watch`, `remove-watch` and `set-validator!` throw `ClassCastException` ("class
clojure.lang.Volatile cannot be cast to class clojure.lang.IRef"), as Clojure's do; a volatile's aux words (the field
cell's mark among them) are written at its mint and never after. Pins: `test/vs/volatile_atom_test.vs`, the mesh leg
`toolchain/wasm-threads/tests/progs/g1_y4_vswap_contention_direct.vs` (Act 1 G1 Y4).

## Futures and sleep

**Where a future's body runs.** `(future body)` and `(spawn body)` start their body at creation, as a JVM future submits
to its executor at once; a future nobody dereferences still runs. On the one-thread leg (the shipped CLI, `vs test`)
"on its own thread" is the caller's thread, to completion, before `future` answers: the body is outside the transaction
in force, reads the bindings in force when the future was made (`binding` is conveyed at creation, not at deref) and
cannot `set!` them. On the mesh leg (a program the thread transform has rewired, `toolchain/wasm-threads/`) the body is a task
on a worker's mailbox. `test/vs/future_runs_test.vs` holds the serial contract and
`toolchain/wasm-threads/tests/progs/future_runs.vs` the mesh one.

**What `deref` does.** `@f` blocks until the body is done and answers its value; a body that threw rethrows
`java.util.concurrent.ExecutionException` with the thrown value as its cause on every deref. `(deref f ms tv)` answers
`tv` once `ms` elapse on the mesh leg; on the serial leg the body has already run, so it answers the value and the
timeout bounds nothing — a 500 ms body made on the serial leg has taken its 500 ms by the time the timed deref is
reached. `future-done?` and `realized?` answer whether the body is done (always, on the serial leg, once `future`
has answered), `future-cancel` of a done future answers false, of a pending one on the mesh true, and `future?` is true of
exactly a future. `@@x` is `@` of `@x`, then `@` once more when that answer is itself a derefable — Clojure's nested
`(deref (deref x))` for a future of a future or an atom of an atom, and the value itself for anything else, where
`await` of a non-thenable passes it through (`reader.vs` `vs-read-deref`, `core.vs` `prog-h-deref2`).
That is the compiled `@@x`; `read-string` of the same text stays strict, `(deref (deref x))`, because Clojure's
`read-string` is strict and a form read at run time is data, not a compiled `@@` (the pass-through is C18's compile-time
reading; `reader.vs` rc-mode).

**`yield`.** Inside a future or spawn body the first value given to `yield` — from the body, or from a callback it
scheduled — settles that future and is what `deref` answers; the body's own value is then ignored. A body that never
yields joins its own value; outside any body `yield` answers its argument. The scope is the innermost running future.
The callback half needs the timers of the host (`test/vs/yield_timer_test.vs`).

**Named workers.** `(spawn {:id :name})` answers a handle to a named persistent worker where the mesh can keep one; on the
one-thread leg it throws `UnsupportedOperationException` "named persistent workers need the mesh host". `(in target body)`
answers the future of the body for every target (`:pool`, `:cloud-pool`, a worker handle, or a provider registered with
`register-thread-provider!`, which runs in-process); `:inline` is VSv2's own target and answers the value; an
unregistered target throws `IllegalArgumentException` "thread-dispatch: unknown target <target>".

**Sleep.** `Thread/sleep` and `sleep` block the calling thread for at least the requested milliseconds (WASI
`poll_oneoff`; `core_census_renames_test.vs` measures the precision). They answer a derefable of nil — a realized
atom, so `@(Thread/sleep 1)` and `@(sleep 1)` are nil — which `runtime_features_test.vs` and `runtime_futures_test.vs`
hold; `(java.lang.Thread/sleep 1)` answers nil itself, as the JVM's does (`pkt_a6a_lang_test.vs`). ASYNC-10 is decided
this way and not as "answer a bare nil": a bare nil would make those two files' `@(Thread/sleep 1)` a
NullPointerException (`(deref nil)` is Clojure's), and no test is rewritten to follow a change.

## Errors: what a catch receives

The runtime raises its own errors — an index out of range, a wrong number of arguments, a division by zero, a value a
function cannot take — by throwing a Throwable of the class the JDK would throw (UP1 A3: "every runtime raise a
THROWABLE of the JDK's class; `ex-info` an `ExceptionInfo`"). The thrown value is a map carrying the class in `:vs-type`
and the text in `:message`: `(nth [1 2] 5)` throws `{:vs-type "java.lang.IndexOutOfBoundsException" :message "nth:
index out of bounds: 5"}`, and `(type e)` of it is that class. A `catch` takes it by class
(`(catch ArithmeticException e …)` catches `(quot 5 0)`), by a superclass (`(instance? Exception e)` is true) and by
`:default` or `Object`. `(ex-message e)` is the message (`(/ 1 0)` gives "Divide by zero") and `(ex-data e)` is nil.
`ex-info` throws an `ExceptionInfo` (`clojure.lang.ExceptionInfo`) carrying its message and its data map:
`(ex-message e)` is the message and `(ex-data e)` the map. A thrown value that is not a Throwable — a program's
`(throw "x")`, a keyword, a symbol — is thrown as itself, and `(ex-message e)` and `(ex-data e)` of it are nil, as
ClojureScript answers nil for the message of a thrown value that is not an Error (the JVM throws a
`ClassCastException` for `(throw "x")`; this runtime does not). `nth` raises with the runtime's messages —
`nth: index out of bounds: <i>`, `nth: index must be a number, got <type>`, `nth: can't apply to <type>`, `nth:
unsupported collection type 0x<byte>` — in every call shape, and with a not-found it answers the not-found instead:
`test/vs/nth_errors_test.vs` holds them; `test/vs/error_representation_test.vs` holds the representation.

An error nobody catches ends the program with `RUN-TRIP form <k> throw …` on stderr and exit code 1. `vs -e` prints it as Clojure
prints an exception, whatever the line did before: `vs -e '(/ 1 0)'` says `throw #error {  :cause "Divide by zero"  :via
[{:type java.lang.ArithmeticException …`. A compiled program says so only once it has caught or made an exception; before
that it prints the map itself, `throw {:vs-type "java.lang.ArithmeticException", :message "Divide by zero", :cause nil}`, as
`vs -e` did until 2026-12-26.

`eval`, `load-string` and `load-file` in a `vs -e` line are the ready evaluator's: a compiled program has none and throws "eval
needs the REPL". So a name the evaluator lacks (`pmap`, `future`, a rare host class) is, inside such a text and after it, an
error of the line's own: `vs -e '(eval (quote (pmap inc [1 2])))'` says "Unable to resolve symbol: thread-pmap in this context" at
once, exit 1; until 2026-12-26 it was compiled for minutes and then ended in the error above. In the line's own text `pmap` is
compiled, and answers.

## Calling a vector: two differences kept

A vector called on one argument is its bounds-checked `nth` (`program_runtime.vs` `leg_W1`), so a key past the end throws
as Clojure's does, and its key is a whole number: any other key is Clojure's IllegalArgumentException "Key must be integer",
for a vector, a subvector and a map entry alike (`vector_invoke_test.vs`). Until 2026-12-25 (pair
`7e9b17a4afec7c58`) `([10 20 30] 1.5)` answered 20.

| call, `v` = `[1 2 3]` | ValueScript | Clojure 1.12.0 | ClojureScript (its source, r1.12.134) |
| --- | --- | --- | --- |
| `(v 1.5)` · `(v nil)` · `(v :a)` · `(v 1/2)`, also through `apply`, `mapv`, `comp` | IllegalArgumentException "Key must be integer" | the same | any number is an index; nil and `:a` are Error "Key must be integer" |
| `(v 1.0)` | `2` | IllegalArgumentException "Key must be integer" | `2`: `1.0` is `1` |
| `(v 0 1)`, a second argument | `1`: the second argument is the not-found value | ArityException, 2 args | since 1.11.4 a vector takes one argument; up to 1.10.879 the second was the not-found value, and it still is for a subvector and a map entry |

- **Kept:** an integral double as a key. The call is one row of the runtime for both dialects and a key carries no dialect, so
  the row takes ClojureScript's answer: no element is read that the number does not name.
- **Kept:** the two-argument call, as older ClojureScript had it.
- `(get v 1.0)` and `(nth v 1.0)` have rules of their own (nil and `2` in Clojure).

## `reduce` over `map` of a vector: the order of the two functions' effects

`(reduce F init (map g v))` written as one form, `v` a vector and `g` not known to be pure, calls `g` and `F` in turn, an
element at a time. Clojure's `map` reads a vector 32 elements ahead. Measured 2026-12-25, pair `7e9b17a4afec7c58`, with a `g`
and an `F` that print, `v` = `[1 2 3]` (`fold_fusion_test.vs`, `evaluation-order`):

| | printed |
| --- | --- |
| ValueScript | `g 1 F 1 g 2 F 2 g 3 F 3` |
| Clojure 1.12.0 | `g 1 g 2 g 3 F 1 F 2 F 3` |

The result is the same; only effects show the difference. It has been so since 2026-12-03, for speed: the analyzer turns the form into
one walk of the vector (`src/vs/analyzer.vs`, THE FUSED REDUCE-MAP). A list keeps Clojure's order, one element at a time.
**Open:** six checks of `fold_fusion_test.vs` ask for Clojure's order and are red. Whether the order or the checks change is
not decided.

## A record's class: three open faults

Measured 2026-12-25 on pair `7e9b17a4afec7c58`, with `(defrecord R [a b])` in a program that carries `vs.interop`, beside
Clojure 1.12.0:

| form | ValueScript | Clojure |
| --- | --- | --- |
| `(instance? clojure.lang.IPersistentMap (assoc (->R 1 2) :c 3))` | `false` | `true` |
| `(ifn? (assoc (->R 1 2) :c 3))` | `true` | `false` |
| `(extend-protocol P clojure.lang.IRecord (m [_] :irec))`, then `(m (->R 1 2))` | throws "No implementation of method: :m … found for class: …R"; `(satisfies? P (->R 1 2))` is `false` | `:irec`, `true` |

`vs.interop` knows a class's interfaces from its registration, and a record that declares none registers none. Protocol
dispatch knows a record's own interfaces (`IRecord`, `IPersistentMap`, …; `core.vs` `prog-h-proto-supers`) for a record with a
key beyond its fields alone, not for one as its constructor made it. Until the next release, extend the protocol to the
record's own type: `(extend-protocol P R (m [_] :r))` answers. `map?` is right for every record.

## Objects of host classes: open faults of the collection functions

Measured 2026-12-25 on pair `7e9b17a4afec7c58`, a compiled program and `vs -e` alike, beside Clojure 1.12.0. The runtime holds
an object of a host class (`java.util.ArrayList`, `HashMap`, `HashSet`, `ArrayDeque`, `LinkedList`, `TreeMap`, `StringBuilder`,
what `Arrays/asList` answers) as a map with the class's name and its state, and these functions read that map, not the
collection:

| form | ValueScript | Clojure |
| --- | --- | --- |
| `(count s)`, `s` an ArrayList of one or of three elements; the same for the other collection classes | `2` | `1`, `3` |
| `(count b)`, `b` a StringBuilder of two characters | `3` | `2` |
| `(get m :a)` · `(:a m)`, `m` a HashMap with `:a` | `nil` | its value |
| `(contains? m :a)` · `(contains? h 1)`, `h` a HashSet with 1 | `false` | `true` |
| `(nth s 1)`, `s` an ArrayList | UnsupportedOperationException | the element |
| `(= s [1 2 3])`, `s` an ArrayList of 1 2 3 | `false` | `true` |
| `(map? m)`, `m` a HashMap | `true` | `false` |

Right today, and the way round it: the class's own methods (`.size`, `.get`, `.containsKey`, `.contains`, `.length`), and what
goes through the elements: `seq`, `first`, `keys`, `map`, `reduce`, `sort`, `empty?`, `str` and `into`, so `(count (seq s))` and
`(into {} m)`. `(count xs)` is right for a Java array, for `List/of` and for a HashMap's `.keySet`.

`*out*` bound to a `java.io.StringWriter` is not written to: `(binding [*out* w] (println "in"))` prints to standard output
and leaves `w` empty, where Clojure's `w` holds the line. `with-out-str` is right. `(.write *out* "x")` is refused
("No matching method write"); in Clojure it writes.

## `recur` to the head of a fn or a method: two open faults

Found 2026-12-25. A compiled fn that uses a local of the function around it and calls `recur` to its own head, not to a `loop`,
puts the new values into the wrong places: it never ends or answers wrong, without a message.
`(defn c3 [k] (fn [n] (if (= n 0) k (recur (dec n)))))`, then `((c3 7) 3)`, does not end; Clojure answers 7. Write a `loop`
inside the fn, or call the fn by its name. A line that the ready evaluator of `vs -e` answers is not concerned. Repaired in
the next release.

A `recur` to the head of a method of `reify`, `deftype` or `defrecord`, written as Clojure writes it, without the object, is
refused, compiled and in `vs -e` alike: `(down [this n] (if (= n 0) :done (recur (dec n))))` reads "Mismatched argument count to
recur, expected: 2 args, got: 1". A `loop` inside the method is the way round it:
`(down [this n] (loop [n n] (if (= n 0) :done (recur (dec n)))))`.

## A `reify` written by a macro's syntax quote: an open fault

Found 2026-12-25. The syntax quote writes `clojure.core/reify`, which the compiler reads as a call, so the program is refused:
with ``(defmacro m [x] `(reify P (~'go [this#] [~x 1])))``, `(m :d)` stops with "Unable to resolve symbol: this__f…__0__auto__ in
this context", the method's own parameter. Write `~'reify` in the macro. A `reify` written directly is not affected. Repaired in
the next release.

## eve's atoms: an open fault

Found 2026-12-25. A program that uses eve's own atoms (`vs.atom`) cannot read a map, a vector, a set or a list back from one:
`deref` throws `mmap-atom: unknown root value type-id`. The records tool kept only the last of the statements that one source
form makes, so eve's registrations of its readers are missing from the stored records. The repair needs all of eve's records
made anew and comes with the next release.

## `.replace` of a string: an open fault

Measured 2026-12-25 with `vs -e`, beside Clojure 1.12.0. The host method `.replace` changes the first match only, where Java's
changes every one: `(.replace "aba" "a" "c")` answers `cba`, Clojure `cbc`; the same with characters, `(.replace "aba" \a \c)`,
and `(.replace "a.b.c" "." "/")` answers `a/b.c`. `clojure.string/replace` is right, `(clojure.string/replace "aba" "a" "c")`
answers `cbc`, with a string, a character or a regular expression. Repaired in the next release.

## `print-method` onto `*out*`: an open fault

Measured 2026-12-26. `(print-method 1 *out*)` prints `1` in Clojure 1.12.0. Here it throws, compiled "print-method: the writer is
no java.io.Writer", in the ready evaluator "No matching method write found taking 1 args for class java.lang.Object": `*out*` is
no `java.io.Writer`. Onto a `java.io.StringWriter` it writes, `(let [w (java.io.StringWriter.)] (print-method [1 "a"] w) (str w))`
answers `[1 "a"]`; to print a value, `pr`.

## A reified interface, and three a type may implement: six open faults

Measured 2026-12-26 with `vs -e` and compiled, beside Clojure 1.12.0; both print the same. `T` is `(deftype T [a] …)`.

| Line | Here | Clojure |
| --- | --- | --- |
| `((reify clojure.lang.IFn (invoke [_ x] (+ 4 x))) 1)` | `nil` | `5` |
| `@(reify clojure.lang.IDeref (deref [_] 7))` | throws "deref: not an atom or volatile" | `7` |
| `(sort (reify java.util.Comparator (compare [_ a b] (- b a))) [1 3 2])` | `(2 3 1)` | `(3 2 1)` |
| `T` with `Comparable` (`compareTo` over `a`): `(sort [(T. 5) (T. 4)])` | throws "Cannot compare" | the one with 4, then the one with 5 |
| `T` with `clojure.lang.IReduceInit` (`(reduce [_ f i] (f i a))`): `(reduce + 1 (T. 4))` | throws "Don't know how to create ISeq from: object" | `5` |
| `T` with `Iterable` (`iterator`): `(seq (T. 4))` | throws "Don't know how to create ISeq from: …T" | `(4)` |

A compiled program has two more. An `IFn` type called with no argument or with three throws a ClassCastException; with one or two
it answers. A record or type that is no `IFn` answers `nil` when it is called, `((->R 4) :a)`, where Clojure throws
ClassCastException, unless the program uses a host class. `vs -e` is right in both.

Around them: a `deftype` in place of the `reify` answers for `IFn` and `IDeref`; `sort` takes a function, `(sort (fn [a b] (- b a))
[1 3 2])`; `(compare (T. 4) (T. 5))` is right, so `(sort compare [(T. 5) (T. 4)])` sorts.

## Names of `clojure.core` in a backquote: an open fault

Measured 2026-12-26, beside Clojure 1.12.0. A backquote does not know every name of `clojure.core`: `numerator`, `denominator`,
`class`, `unchecked-inc` and the other `unchecked-` functions, `line-seq`, `print-method`, `print-dup` and `default-data-readers`
are written into the macro's own namespace, `my.app/numerator` where Clojure writes `clojure.core/numerator`. The program compiles
without a message and stops when it reaches the line, with `RUN-TRIP form 4 my.app/numerator`, which no `try` catches; a
`(defmethod print-method …)` in a template stops with "defmethod: not a multimethod". Around it: write the bare name with `~'`,
``(defmacro half [x] `(~'numerator ~x))``. Outside a backquote the names are right. `print-method`, `print-dup` and
`default-data-readers` are repaired in the next release, the others after it.

## The name of an interface: an open fault

Measured 2026-12-26. `(str java.lang.CharSequence)` is "interface java.lang.CharSequence" in Clojure 1.12.0 and in the ready
evaluator (`vs -e`); a compiled program says "class java.lang.CharSequence", as `vs -e` did before. `(println
java.lang.CharSequence)` prints `java.lang.CharSequence` in all three.

## The hash of minus zero: an open fault

Measured 2026-12-25. `(= 0.0 -0.0)` is `true` and `(= (hash 0.0) (hash -0.0))` is `false`, and so for a vector or a map that
holds one; in Clojure 1.12.0 both are `true`. `hash` is eve's hash of the value's bytes, and the two zeros' bytes differ.
`get`, `contains?`, sets, `count` and `frequencies` treat the two as one key, with 100 entries and with vectors as keys too.
**Open:** which of the two changes is not decided (`test/vs/pkt_a2_numbers_test.vs`, one check red).

## Strings: three index units

A string is read in three units, and an index pairs with its own unit. Clojure answers one unit for everything; the
differences below are the price of keeping a binary value an ordinary string (`docs/abi.md` §Bytes: a file read and
written back is the same file).

| unit                                  | what reads it                                                                                                                                                                         | `"héllo"`                                                                                                                |
| ------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------ |
| **chars** (UTF-16 units, B1)          | `count`, `nth`, `get`, `seq`, `subs`, `clojure.string/index-of`, `last-index-of`, and the JDK String methods `.substring`, `.indexOf`, `.lastIndexOf`, `.charAt`, in a user namespace | `(count s)` 5, `(clojure.string/index-of s "l")` 2, `(subs s 1 3)` "él", `(.indexOf s "l")` 2, `(.substring s 1 3)` "él" |
| **UTF-8 bytes**                       | the host methods Java's String lacks, `.-length`, `.charCodeAt`, `.slice`, in every namespace; `.indexOf`, `.lastIndexOf`, `.substring` in the language's own                         | `(.-length s)` 6, `(.slice s 1 3)` "é", `(.charCodeAt s 1)` 195 (the first byte of é)                                    |
| the language's own `count` and `subs` | a namespace marked `{:vs/lang true}` reads them in bytes, as the host methods do                                                                                                      | `(count s)` 6                                                                                                            |

**The pairing rule.** An index pairs with the view that produced it. In a user namespace the JDK String methods are
Clojure's, so `subs`, `.substring`, `clojure.string/index-of` and `.indexOf` all count chars (the analyzer lowers
`.substring` to `vs.core/char-subs`, c6283, and 2-arg `.indexOf` / `.lastIndexOf` to `vs.core/prog-h-jindex-of` /
`prog-h-jlast-index-of`, D69) and every pairing of them answers Clojure's value, `"llo"`, for `s` = "héllo" and "l". The
byte view is the methods Java's String lacks: `.-length` and `.slice` count bytes, so `(.slice s (.indexOf s "l"))`
mixes a char index (2) into a byte slice, which starts inside the é — on ASCII text the units coincide and the mix is
harmless; on any other text it slices wrong, silently. In the language's own namespaces `.indexOf`,
`.lastIndexOf` and `.substring` stay the host leg's bytes. `.charCodeAt` reads a byte: `(.charCodeAt "𝄞" 0)` is 240, not the UTF-16 lead surrogate 55348
(`(int (nth s 0))`, as Clojure's `.charAt`). A char is a UTF-16 unit (docs/binary-native.md §3.1, B1, superseding UP1
A1's code points): a character past the BMP is two chars, its surrogates, and a cut between them a lone surrogate, held
as its 3-byte generalized UTF-8 form; text joins the two halves back into the character. The bytes of a string as a seq are `.getBytes`. `.-length`, `.charCodeAt` and `.slice` keep the
byte view in a user namespace on purpose: the binary ABI (`abi.md` §Bytes) and the programs written against it read
bytes by them. `test/vs/numerics_strings_test.vs` (`ns3-*`, `nf2-charcodeat-byte-domain`) pins the three domains on U+1D11E;
`string_units_pairing_test.vs` pins the pairings, `up1_host_surface_test.vs` the dot forms' char view.

## Regexes: equal only to themselves

A regex is equal only to itself, as Clojure's `java.util.regex.Pattern` is: `(= #"a+" #"a+")` is false — two literals
are two regexes — and `(let [r #"a+"] (= r r))` is true. A collection holding a regex follows `=`: `(= [#"a+"]
[#"a+"])` is false, and as a map key or set member it meets only a key holding that same regex — `(get {[#"a+"] :hit}
[#"a+"])` is nil, `(contains? #{[#"a+"]} [#"a+"])` false, `(count (distinct [[#"a+"] [#"a+"]]))` 2 — while
`(let [r #"a+"] (get {[r] :hit} [r]))` is `:hit`. The kernel images a regex child by its block, not its pattern
(`src/vs/kernel/wasm/eve.vs` `_slot_image`), so a value's content address over a regex is per object; compare
patterns with `(= (str r1) (str r2))`. `test/vs/composite_key_test.vs` holds the contract.

## Regex dialect: java.util.regex, with one documented refusal

The regex engine is a from-scratch java.util.regex-compatible implementation (parser + matcher over
UTF-8 bytes and whole code points; `src/vs/kernel/wasm/program_runtime.vs` `$rx_*`, `re_compile`), not the
old Thompson-NFA phase-6 list its early docs describe. It supports everything java.util.regex does **except**
`\N{name}` — backreferences, lookaround, `\p`/`\P` properties (general categories, binary properties, the POSIX and
`java*` classes, scripts and blocks), inline flags (`(?i)` etc.), named groups, `\G`, `\X`, `\b{g}`, any repetition
bound up to Java's `Integer.MAX_VALUE`, and `CANON_EQ` all work (the plan's "refused" premise was stale; measured
2026-10-11, and the refusal list that followed it served in full by L10, 2026-10-13 — `\N{name}`, its
last entry, on the ruling of the same day).

- `\G` matches where the previous match ended (the start of the search before any): in a `re-seq`, `replace` or `split`
  walk that is the previous match's end, in `re-find` of a matcher the matcher's own last position.
- `\X` is one extended grapheme cluster and `\b{g}` a cluster boundary, as the JDK's `Grapheme` reads UAX #29 for
  Unicode 15.0 (`(re-seq #"\X" "e\u0301ab")` is the two-code-point cluster and then `"a"`, `"b"`).
- A script property — `\p{IsLatin}`, `\p{sc=Latin}`, `\p{script=Latn}` — matches by `Character.UnicodeScript.of`, a block
  property — `\p{InGreek}`, `\p{blk=BasicLatin}`, `\p{block=Basic Latin}` — by `Character.UnicodeBlock.of`, both Unicode
  15.0. The name is read as `UnicodeScript.forName` / `UnicodeBlock.forName` read it (case-insensitive; a script's ISO 15924
  code is an alias; a block's name has the underscored, the spaced and the run-together spelling); an unknown name is
  `PatternSyntaxException` "Unknown character property name".
- Under `CANON_EQ` (`(?c)`) a character class and a `\p` property are Pattern's `NFCCharProperty`: the grapheme cluster
  at the position, NFC-normalized, tested as one character (`(re-find #"(?c)\p{L}" "e\u0301")` is the two code points).

`\N{name}` is the character of its Unicode name, resolved as `Character.codePointOf` resolves it: the name
inside the braces is trimmed and case-folded, the table is the JDK's name map (34,887 names — every formal
name and the control characters' names; no derived Hangul-syllable or CJK-ideograph names, as on the JVM),
word-indexed into the regex module as its third blob (362,241 bytes), and a name the map does not hold is a
`PatternSyntaxException`, "Unknown character name [<name>]". Nothing in the dialect is refused any more:
the refusal list is empty (its last entry, `\N{name}`, was served on the ruling of 2026-10-13).

Named divergences from the JVM: positions are UTF-8 offsets over whole code points, so a match never starts,
ends or steps back between the halves of a supplementary character where Java's UTF-16 search can; the
backtracker stops past 10,000 nested steps with a `StackOverflowError` where the JVM's limit is its thread's
stack; a script or property name is read as ASCII (the two non-ASCII letters whose English upper case is ASCII excepted).
The character-class table follows
Java (`\s` is `[ \t\n\x0B\f\r]`, the ASCII space included — U+00A0 does not match, unlike JS). `clojure.string/replace` follows
Java's `appendReplacement` grammar (`$n` a group, `${name}` a named group, `\c` literal c; anything else after
`$` throws `IllegalArgumentException` "Illegal group reference") — JS's `$&`, `$$`, `` $` ``, `$'` are gone.

`test/vs/numerics_strings_test.vs` holds the contract: `ns4-backref-supported`, `ns4-lookaround-supported`,
`ns4-unicode-property-supported`, `ns4-inline-flags-supported`, `ns4-char-class-s-dialect`, `ns4-positive-pins`,
`ns5-replace-dollar-amp-throws`, `ns5-replace-dollar-dollar-throws`, `ns5-replace-group-ref`, `ns5-replace-fn`;
`test/vs/regex_refusals_supported_test.vs` holds the served constructs above.

## Pages: page-addressed pointers, the page fault and tiers

Every 1 MB region of the slab is a PAGE whose header carries a 16-byte page CID, salted per boot by the host's entropy
(WASI `random_get`). Every child slot names its child by that CID and the child's offset (kernel `eve.vs`,
`copy_block_sha_to_slot`), and every kernel reader resolves a child through it (`eve_slot_resolve`): the region the
offset lies in when it carries the CID, else a page adopted into this slab under that CID (the CID-to-region table),
else the page is not resident — a PAGE FAULT. As in VSv1 (`1b37d45e:src/vs/eve/sio.js:713`), the fault is transparent
to the program: the kernel throws the slab's one exception tag (declared by the kernel; the bake merges it with the
boot's — a tag import is refused, `import kind 4 unsupported here`), program-runtime catches it at the row that
entered the kernel, asks the installed tier (`vs.tier/install!`) for the page by its CID, adopts it and runs the row
again. A fault no tier can serve is `java.lang.IllegalStateException` "page <32 hex digits> is not resident …".

The tiers are `.vs` (`vs.tier`): a map the program holds, an object store by presigned URL through `vs.host` `fetch`
(with a digest manifest: bytes that are not the page throw naming its CID). Under `(set-defer-seal! true)` and inside a
`transduce` a child slot's SHA field is written as zeros (its page CID is still filled); a seal computes a deferred
child's image on demand, so values seal — and compare, and key maps — exactly as when sealing is eager.

The knobs keep VSv1's names: the slab directory `cachePath` (`--cache-path` / `VS_CACHE_PATH`), the working-set bound
`heapCapacity` in bytes (`VS_HEAP_CAPACITY`), the warm-start root `runtime-atom` (VSv1's runtime atom).

### The working set: what stays resident under a bound, and where a policy's exception goes

`(vs.tier/working-set! bytes)` installs the working-set policy in the read rows: one row entry in 4,096 runs it, at the
row's ENTRY (after the row's arguments were evaluated), never inside a page-fault serve, one run at a time.

**In a program with units the policy runs AT REST (2026-12-05).** While any thread has a unit open (`rt-unit-begin`: a
request of `vs.base.http-server/serve`, an event of `vs.http.net`, a mesh task) no row runs it; the `rt-unit-end` that
leaves no unit open on any thread runs it, after its toss, in a unit of its own (program_runtime.vs
`pm_policy_at_rest`, kernel `tally_units_open`). The reason, measured: the hold ledger the bullets below describe is
deleted (memory-model.md, the ledger row) — a value a map, an atom or an argument map stores holds no region, only a
let / loop binding does — so a policy run inside a request evicted pages the request still read through its maps
(chat01's recorded Durable Object turns replayed through `aegis.broker.main/handle` under a 4-region bound: the second
pass's first cas-root refused `claim/foreign-block`; at rest the same three passes answer every turn as the unbounded run
does, at most 4 adopted pages resident). At rest no frame holds anything. A unit's own adoptions are
not bounded inside it: the bound holds between units. A program that opens no unit keeps the read-row tick, with the
exposure the ledger's deletion left. The bullets below describe the ledger-era build and are history where they name
the ledger. Under
`vs-eve-host --cache-path` (`:file`) eviction drops a region's pages and the next access refaults them at the same
address, so nothing a program holds moves. Everywhere else (`:memory`) the policy evicts ADOPTED pages and the kernel
reuses their regions for later adoptions, gated by retire.vs's epochs (`retire_begin_read` / `retire_end_read`): a region
is handed out again only once no reader pinned on an epoch that could see it.

- **Inside one row, no evicted region is reused.** Every row that enters the kernel pins an epoch for its whole
  duration — at its entry once the slab has adopted or registered a page (only those are ever evicted and reused), else
  at its first page fault, before it adopts one — taken before the policy runs and released when the row answers or
  throws; so no region evicted during the row, by its own tick or by another thread, is reused before the row is over
  (L14 unit 7 round 2). This is the kernel's reader-safety inside a row, not the contract for held values (next
  bullet), and nothing a program writes depends on it.
- **What the program holds BETWEEN rows is the form's own data.** A value a form holds — a let binding, an argument
  in flight, a temporary — lives as the form's data in the runtime atom, and it always reads its own bytes: the
  working-set bound governs whether its page stays RESIDENT, never what it reads. A program does not pin to hold a
  value across rows, and correctness never depends on `(vs.tier/pinned f)`. Values reached again from a root are
  likewise safe: an evicted page faults and is reloaded.
- **How the build keeps it (L04 MF1, 2026-10-14; round 3: a hold is owned by whatever reaches the value, and lives as long as that
  owner).** Every hold is a COUNT on a region, and nothing dedupes by region: a let local and a closure's capture of the same value
  are two holds. A value a form BINDS to a let or loop local — one whose machine type is a slab offset, never a scalar the
  analyzer typed raw and never a literal or a known scalar by shape (an arithmetic or compare result where the callee names the core's
  own; a unary `+` or `*` is the identity and IS held) — is held where it is bound: the emitted code calls the leg `r.h` right after the
  `local.set`, and when the value lies in an adopted page that page's region is HELD (kernel `eve_region_bind`: a range check and a
  count, no allocation for any other value) until the binding's scope ends — `r.l` at every value exit of the let, at every leaf of a
  loop's tail walk and at the recur, which holds each new value where it is produced and gives back the values it replaces only once
  EVERY arg is evaluated (a later arg may still read an old one). A closure's capture of a page value is its own count
  (`closures.vs cap_store`), released by the unit's end for a closure that dies with its unit; a value an atom, a var, a `def` or a side
  table stores — a closure, a collection, a fresh root whose children are page values — is held by the hold ledger, which reaches
  into everything the stored value reaches (a collection's nodes and children, a closure's captures): each counted block in an adopted
  page holds its region on the ledger's own 0 -> 1 transition and releases it on the -> 0 transition, the swap that replaces the
  stored version. The ledger resolves a child whose page the policy has already evicted (the region still carries it), so a store
  made after the eviction holds it and the release after the eviction finds it. So a value read back from a store by a later form is
  held by the store's own hold, a closure stored in an atom keeps its captured values' bytes across units, and a form that scans N
  pages and binds nothing holds no region: a loop binding one page value per iteration holds one at a time, so the bound below (64 + 4
  regions claimed) stands for what a unit scans and drops. A STORE pins what it reaches (a map held by an atom keeps the regions of
  the adopted pages it was resident in when stored, until replaced): the bound governs scans, not what an atom holds. The policy
  may still evict a held page — residency is the bound's — but the region's REUSE, the transition that would replace the value's
  bytes, is refused while it is held. What a throw's unwinding skips stays on the thread's hold list and is released by the unit's
  end: the top-level form (THE LINK calls the form's end after each), a task of the loop (`task-run!`), a request (`serve`), a task of a
  mesh worker; nested units release only their own. A run's start resets the hold counts (THE LINK's run-begin hook: a persisted
  slab's stale unit-list counts). What this costs, named: a call of `r.h` per offset-typed binding and of `r.l` per scope exit (a range check each: 8.3 ns per binding in the common case where the value is not in an adopted region, 122 ns where it is; `hold_cost.py`, `port_direct_pin.py --cost`; round 4's closure test in the legs adds a load of the value's first word to the common case — measured `r.h` + `r.l` per binding outside any adopted page 5.0 / 6.8 ns on the round-3 legs and kernel -> 15.5 / 12.5 ns on round 4's, two interleaved runs of `port_direct_pin.py --cost` on a box at load ~10 (noisy: about +7 ns, the price of MF-1 on every offset-typed binding), 75.7 / 99.9 -> 101.9 / 77.3 ns over an adopted-page value (within the noise)); the emitted code grows by +1,153 B (+3.32%) on one `core.vs` window (`compile pair w0:32`, 35 modules, the tree after the L09 merge: 34,695 B with no holds, 35,848 B with them; before that merge 34,649 -> 35,789 B = +1,140 B, +3.29%; round 2b's emitter 35,782 B on the older core.vs) — the round-2b headline `+725 B / +2.1%` was measured against a hold-DISABLED link that already carried the two extra imports in every frame, and understated it — with compile time within noise (36-43 s wall, 29.7-32.7 s user on the merged tree, base and with interleaved on a shared box); and a store of page values counts each adopted-page block it reaches as one ledger entry (the ledger's capacity — 56 x 65,500 = 3,668,000 entries — is spent on such leaves too: one entry per DISTINCT adopted-page block plus the nodes, measured 0.23-0.33 an entry a key, so about 2.8-3.0 million keys of distinct page values fill it; once DEGRADED a later store holds nothing, neither ledger nor region, and its pages' regions are unprotected — named, not bounded per leaf). Limits, stated: an unbound value the form keeps only inside another
  value (an element of a vector it built from answers) is not held; a value returned out of its let is unheld from the let's exit (the
  caller's own binding, if any, holds it); between a row's pin being released and the binding's hold being taken another THREAD's
  eviction and reuse of that region is possible (one thread: none); a thread that dies holding leaks its regions (never reused: leak
  over use-after-free); the run-begin reset zeroes the counts the ledger took for values an atom stores in a persisted slab image, and the rebuild gives them back (round 4, the round-3 audit's MF-3: a persisted slab image carries the ledger and the region counts — run 2 sees (the root's ledger count, its child's region hold) = (1, 1) — and the bare reset left (1, 0), after which the replacing swap's ledger release STOLE the hold a let of run 2 had on the same child (held 0 under a live binding; `probe_child.py`, `frame_exec.py` E7); `rt-hold-reset` now calls the kernel's `retire_hold_rebuild` right after `eve_hold_reset`: one region hold per live ledger entry of an adopted page, under the ledger mutex — no ledger or a DEGRADED one rebuild nothing); a closure a form BINDS holds what it captures (round 4, MF-1: `r.h` / `r.l` on a closure block reach the kernel, whose bind / unbind descend its capture slots — a closure read back from an atom by a later form kept its captures' bytes only until the replacing swap, `probe_capture.py` P4, `frame_exec.py` E6); a let-bound COLLECTION holds nothing of a closure inside it (measured, round 4, `probe_rand.py` with `PROBE_RAND_BIND_KINDS=14415`: a vector of closures bound by a form, its closures' captured page regions reused — their captures are raw offsets, where a collection's page children re-fault by CID; the descent is the closure's own, a collection walk is the ledger's and was not extended to a binding: a further kernel change, named), a closure capturing closures more than 64 levels deep is not held through its innermost levels, the descent's work is per path (a closure DAG with shared captures walks 2^depth paths; the bound of 64 is on recursion, not work), and a closure handed to the next unit by something that is not a store (a task result, a promise, a response) is held by nothing after its unit ends (the audit's X17: named); a TOCTOU between the ledger's resolution of an evicted child and its region hold (another thread's reuse in between) leaves a hold on the region's new occupant and the child uncounted — a leaked hold, never a use-after-free (the audit's N10: closing it needs a claimed bit in the hold word, an alloc.vs protocol change, not taken); a mesh worker's task is a hold unit only when the link's names carry the program rows `prog:vs.core/rt-unit-begin` / `rt-unit-end` (round 4, MF-2: transform.py looks them up as program rows now; a builder whose program-runtime predates them leaves the task without a unit: every closure capture hold and every throw-skipped hold a worker makes stays held for the pool's life — a leak, never a use-after-free). The conformance tests, green with the fix: L04's `test/xfail/retirement-epochs/kernel_direct.py mf1`, `hold` and `bind`
  (proofs (a)-(d), M3), `probe_capture.py` and `probe_child.py` (a capture survives the let's exit; a stored closure outlives its
  unit; a stored root's children are held and released; a bound closure holds its captures; the reset's rebuild), `probe_rand.py` (a 30-seed randomized property over stores, binds and churn), `frame_exec.py` (the emitter's frames RUN against the real kernel and legs: E1-E5; the real legs on a bound closure and the real reset: E6 E7),
  `test/xfail/persistence-tiers/port_direct_pin.py --hold --scan --units` (the real port's rows and legs), `binding_holds_emit.py` (the
  emitter's sequences, and the call-shape exclusion in a language namespace), and `cross_row.py` (the same replay through the read-row
  guard's calls, the eviction and the reuse of an unheld region both asserted).
- **A row's pin is retire.vs's pin token** (L04's pin window, `dfe4fd22f`): `retire_begin_read` answers the epoch mod 2^31,
  never negative once a pin was taken, so the guards' "g < 0: no pin" cannot take a live pin for none past epoch 2^31 (the
  round-2 audit's N-F; `port_direct_pin.py --epoch-wrap` runs a row at epoch 0x80000010); -1 only when the readers ring could
  not be claimed, and then retire.vs stops the gate (nothing evicted or retired after is reused or freed).
- **The ring's first claim may leak regions, boundedly.** The first pin claims the readers ring (`claim_region`, then a CAS);
  N threads whose first pins race leave up to N - 1 claimed regions idle, once per slab lifetime (retire.vs documents it;
  `ring_claim_race.py` measures it).
- **The bound is on the data regions in memory, not on any instant and not on the whole resident slab.** A policy run
  ends with at most `bound` regions' data pages in memory, but the allocator's page walk keeps 32 pages of every claimed
  region's header resident (measured), so after a run up to bound x 256 + 32 x claimed pages are in memory (at 1,000,000
  elements and 1,922 claimed regions: 304 MiB allowed, 295 MiB measured, under a 64 MiB bound — alloc.vs's residual, the
  L14 work doc §6 hand-off to L02); between runs one kernel
  operation touches what it touches — `persistent!` of a vector transient is ONE row (a compiled program's vector transient
  is a builder array; `persistent!` answers `rt-accvec`, program_runtime.vs `accvec`: n linear conjs into a fresh kernel
  vector). With the read-row hook each conj is a guarded row (`pg_vec_conj_lin`), so the policy ticks INSIDE it every 4,096
  conjs (`accvec_tick.py`, port-direct on the real `rt-accvec`: 5 runs over 20,000 items). A program that drives the policy
  by explicit calls (c9p, compiled by a builder without the guards) cannot run it inside, so the run after `persistent!`
  begins with the whole build in memory (measured: a 300,000-element transient, 14,825 pages in memory before `persistent!`
  and 123,017 after, probes/peak_trace.vs) — the hook leg of C9 on a builder carrying the guards is what measures the
  bounded build. The drivers measure the
  bound at every run (start and end) against an allowance that scales with the claimed regions and states its basis
  (`eve_mmap_tiers.py c9p`).
- **A policy that throws** releases its run (`PR_TIER_BUSY_OFF`) and the row's pin, and its exception is thrown by the
  row that ticked it — whichever read, write or string access that was — as that row's exception: a policy's failure
  (a store that refuses a write-back, say) surfaces in the program's next tier-ticked row, not at the call that
  installed the policy. A program that must not see it there runs the policy itself (`vs.tier/bound!` +
  `vs.tier/run-policy!`, no hook) and catches around that call.

## Parallel dispatch: `pmap`, `pmap-sync`, `=>>`, `auto-par>>`

**The work unit.** `pmap-sync` (and `thread-pmap-sync`, the same engine) applies `f` to the ELEMENTS of its collection,
one future per contiguous slice of `min(n, 4·max(1, W))` slices (`W` = `available-processors`; VSv1's "4× as many chunks
as workers so stragglers don't block"), joined in input order into a vector. **The 3-arity's combiner is a contract,
not an input to this engine:** `pmap-sync`'s own body accepts it and does not use it — the combiner binds where a
fold engages the fold engine (below): a `reduce` written over `pmap-sync`'s result, a `fold` call, or a classified
fold site supplies its combiner to the engine's ordered combine, and a standalone `pmap-sync` call's result is the
same vector whatever combiner was passed. (This re-pins the U2.1 text, which said the combiner "rides the outer
reduce the caller writes": it does, and the engine is where it lands when the outer form is a fold.) An already-chunked input — the `(partition-all 1024 …)` that
`=>>` / `=>` and `auto-par>>` emit — is not re-chunked: its chunks are the elements, so a two-chunk pipeline is two
futures and a one-chunk pipeline takes the serial branch once. `pmap`'s work unit is one 1024-chunk (`m-auto-par-chunk-size`).
The dispatch predicate is a two-arm form: fewer than two units, or a worker thread (a nested dispatch would wait on its
own mailbox), run the serial branch; `available-processors` is never consulted for the branch, so the dispatch
structure a program observes on one thread — the counters `(js/kr.par_spawned)` and `(js/kr.par_serial)`, reset by
`(js/kr.par_reset)` — is the structure the mesh runs. Hostless every "spawned" future runs inline on the caller.
A chunk handed to a worker is the form's own data and its result comes back through the future's join; nothing is pinned
or referenced by position across rows. The counters and the pool's closed flag are places (atoms held by var-table rows),
changed only by an atom swap (`prog-h-place-swap!`), so two threads' bumps both land.

**`pmap` is semi-lazy, as Clojure's.** `(pmap f coll)` answers a lazy seq over the 1024-chunks of `coll` that keeps
`(+ 2 W)` chunk futures in flight ahead of the chunk being delivered — Clojure's own lookahead (`clojure.core/pmap`:
`n (+ 2 (.. Runtime getRuntime availableProcessors))`, where `n` counts element futures; here it counts 1024-element chunks, and no separate bound is taken: the `(+ 2 W)` window is the bound), `W` = `available-processors` (1 on one thread: three chunks;
`--workers N` on the mesh: N+2, a pipeline deeper than the pool) — joining the oldest; so `(take 5 (pmap f (range)))`
terminates having run `f` on at most `(+ 2 W)` chunks (3072 calls on one thread), `(seq? (pmap f c))` holds, and nothing
runs until the seq is realized (Clojure's pmap is inert until realized); elements come in input order; `(pmap f c1 c2 …)`
is Clojure's multi-collection map, serial. The explicit `=>>`/`pmap-sync` pipeline keeps up to 32 futures in flight. VSv1's eager vector is not the contract (`test/vs/fin_u6_semantics_test.vs`).

**The explicit `=>>` / `=>` keep their per-chunk shape.** A fused transducible group runs per 1024-chunk under
`pmap-sync` and the partials concatenate: `(=>> (range 3000) (take 3))` answers `[0 1 2 1024 1025 1026 2048 2049 2050]` —
VSv1 parity, deliberately kept (the user typed the parallel form; a stateful transducer there is per chunk by
contract). `=>` places the collection last in every pipeline head (`thread-last-head?`), so it never swaps a head's
arguments.

**`auto-par>>` classifies.** A transducible group whose steps are all stateless (map, filter, remove, keep, mapcat, cat,
random-sample, replace) dispatches per chunk; a group holding `distinct`, `dedupe` or `take` after a stateless prefix
emits VSv1's split-merge — the prefix and the stateful step per chunk, then ONE sequential merger over the
concatenation (`(distinct …)`, `(sequence (dedupe) …)`, `(take n …)`), then the followups — and every other stateful
transducer (`take-while`, `halt-when`, `drop`, `drop-while`, `take-nth`, `partition-all`, `partition-by`,
`map-indexed`, `keep-indexed`) fuses the group sequentially; in every case the value equals the sequential reference.
The cost gate: a seed whose compile-time size estimate (a vector / set / map literal, `(range n)`, `(range a b)`,
`(repeat n …)`, `(take n …)`, `(vec …)`, `(set …)`, `(vector …)`, `(list …)`) is below `vs.macros/m-auto-par-min-size`
(1024; `m-auto-par-min-size-set` validates: a negative, non-numeric or non-finite n throws) expands to the sequential
shape; an unknown size keeps the parallel shape.

**`available-processors`** answers the threads that will run work: 1 on one thread, the mesh host's `--workers N` under
the mesh (the thread transform rewires the row). `@(thread-warm-pool!)` is that count (a realized delay).

**One engine, two spellings.** With `vs.thread` composed and its names not `:refer`red, the link binds the BARE names
(`thread-future`, `thread-pmap`, `thread-pmap-sync`, `thread-shutdown`, `available-processors`, `thread-warm-pool!`) to the
core rows and `vs.thread/<name>` to the module's own defs; they are one operation and answer the same. `vs.thread`'s
`thread-pmap`, `thread-pmap-sync` and `thread-pmap-chunked` call the core engine rows; `available-processors` is the TCB's worker count on both;
`thread-warm-pool!` (VSv1's optional `n` accepted) is a realized deref-able value of that count on both (VSv1's `Promise<int>`); the pool's
config is ONE place (vs.thread's atom `pool-config`, which the core rows find by its var name; `" vs-pool-config"` when the module is not
composed): `thread-configure-pool` / `thread-pool-config` of either spelling read and write it
and either `thread-shutdown` clears it. The pool's closed flag is ONE place (the
var-table row `" vs-pool-closed"`, core.vs `prog-h-pool-closed?`): `thread-shutdown`, either spelling, sets it and a
`thread-future` of either spelling after it throws `RejectedExecutionException`. Pinned by
`test/xfail/host-interop/hi_lib_thread_names_test.vs`.

**`auto-explain`** answers its form's one-step rewrite, quoted, without evaluating it (a scalar answers itself); the
dispatch decision is the quoted form's metadata: `:vs/dispatch` ∈ `#{:parallel :split-merge :sequential :serial :unknown}`
and `:vs/warning`, a string naming the serial fallback the expander can see — a multi-collection `pmap`, a seed under
the cost gate, a stateful transducer with no split-merge recipe — or nil.

**`fold` and the fold engine.** `fold` is the parallel fold over a splittable source, with Eve's three arities:
`(fold reducef coll)`, `(fold combinef reducef coll)`, `(fold n combinef reducef coll)` — `n` elements per slice,
or the measured chunk size `K = max(117, ⌈N/W⌉)` (the floor is Eve's ten-times rule, measured: a slice's work is at
least ten times its dispatch's swap and carry cost; U2.2-CHANGES §4). A splittable source — a vector by `subvec`, a
`Long` range arithmetically, a line view by line-aligned subviews (`split`) — answers its slices; any other source
answers one slice, itself. The slices run as units through the same dispatch as `pmap-sync`; **W = 1 is the engine,
not a fallback**: one slice over the whole source, with the same discipline — each slice is reduced by `reducef`
from `(combinef)`, never from the caller's INIT; INIT (for `fold`, `(combinef)`) is applied once, as the ordered
combine's first value; the combine walks the partials in slice order, so a slice that threw is rethrown (every
earlier slice completed, so the serial fold reaches that exception first), and a `reduced` partial stops the
combine there, discarding every later slice's result and exception. A slice that cannot keep the fused answer's
grouping (an integral `Double`, a key past 8,191 B, a table cap overflow, an overflow in a per-key `+`) deopts:
every partial is discarded and the original form reruns as written — `VS_F6=0` runs that original form from the
start, so the switch and the deopt target are the same artifact. Over an unsplittable source the engine's one slice
makes the answer `(combinef (combinef) (reduce reducef (combinef) coll))`, the sequential fallback's own shape.
Classified fold sites (a per-key aggregate merge, an associative reducer under the range-lattice proof, a
`^{:combiner f}` hint with its purity proof) engage this same engine from the expansion; a site whose stages can
stop early (`take`, `take-while`, `halt-when`, or a reducing fn not proven `reduced`-free) never engages it and
runs the serial fused arm instead — the one exemption is `=>>`'s per-chunk `take`, a documented site recipe, not
a fold.

**The recipe column.** Every transducer descriptor kind carries its split recipe as data: **stateless** (`map`,
`filter`, `remove`, `keep`, `mapcat` — a stage record is minted per slice and never shared), **split-merge**
(`dedupe`, `distinct` — per slice, then one sequential merger over the concatenation), **sequential** (everything
else). A transducer's recipe is its worst stage's; a fn transducer is one stage and reads sequential.

**`par-xf-apply`** answers exactly `(sequence xf coll)` (empty → `'()`), dispatching on the recipe column:
stateless stages dispatch per slice through the fold engine's chunking; a split-merge transducer runs its
stateless prefix per slice and the remaining stages as one sequential pass over the concatenation; a sequential
transducer (a stateful stage, or a fn transducer) runs in one sequential pass.

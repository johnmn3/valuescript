# Compiler members — what a namespace the builder carries can call

A namespace compiled into the builder (the corpus, and the compiler-side libraries the chain links with it: a **member**)
does not run on the core functions a linked program gets. A program is linked over the core (or the builder) by the
`program` link, which resolves `map`, `rest`, `assoc`, `try` … to program-runtime's native arms. A member is linked by the
generation link over the template cut, so its calls reach the builder's own bodies — for the sequence family, the frozen
pair's, which walk the JavaScript-era `Cons` carrier and trip (`vs.core/cons-cell`, `vs.core/is-empty`). The compiler's
own code is written around that: `jit_wasm.vs` calls no sequence function, `macros.vs` and `analyzer.vs` build forms
through the form accumulator. `vs.compiler-utils` (`src/vs/compiler_utils.vs`) is the kit for the rest.

## How it was measured

`toolchain/member-check <dir> <member.vs>… -- <program.vs> [args]` compiles the member sources with the builder
(`compile pair`, windowed), merges and drophc's the records, links them into a copy of the builder (`pairlink <builder>
<stream>`, the generation link), then links a program over that copy and runs it: every call the program makes into a
member namespace runs the member. Each case below is a one-form defn in a member namespace, called once from a program
(a trip is not catchable there: it ends the run); the same defn then ran as program code. Committed builder `16a239cd`,
2026-10-05.

## The table

| | member | program |
|---|---|---|
| vector literal, `conj` onto a vector, `nth` (2 and 3 args), `count`, `first` / `second` / `last` of a vector, `vec` of a vector, `vector?`, `=` of vectors, `let` destructuring of a vector, `loop` / `recur` | same | same |
| map literal (static keys, dynamic keys and values), `(:k m)`, `get`, `contains?`, `map?`, `count` of a map | same | same |
| core `list` (1–10 args; a kernel list: `coll?` true), the form accumulator + `vs.form-runtime/makeList` (a FORM: `vs.form-runtime/isList` / `form-list?` true, `list?` and `coll?` false), a quoted list literal, `count` / `nth` / `first` of either, `pr-str` | same | same |
| `symbol?`, `nil?`, `coll?`, `js-string?` / `analyzer-string?` (a string, a symbol and a keyword alike), `reader-symbol?` | same | same |
| `=` of symbols, keywords, strings; `name`; `reader-symbol-name`, `reader-symbol-ns`; `vs.reader-host/sym` (1 or 2 args) | same | same |
| `str` of numbers and keywords, `subs`, `count` of a string, `pr-str` | same | same |
| `inc`, `dec`, `+ - * /`, bit ops, `bit-or` truncation (`(= n (bit-or n 0))` is an integer test), `js-nan?` (1 or 0), `str` of NaN / ±Infinity | same | same |
| closures (capture, pass, call), `reset!` / `deref` of a def-literal atom, `when` `cond` `and` `or` `not=`, `throw` of a plain value (a string, a map: a program's `try` catches it), `System/getenv` (wasmtime `--env`) | same | same |
| a fixed-arity defn of up to six parameters called member to member or from a program; a multi-arity defn (1–8 parameters) called member to member | works | works |
| a multi-arity member called **from a program** | — | trips (`RUN-TRIP … <ns>/<name>`) |
| `rest`, `cons`, `concat`, `into`, `mapv`, `map`, `apply`, `empty?`, `subvec`, `seq?` | **trips** | works |
| `assoc`, `zipmap`, `symbol`, `namespace`, `keyword?`, `string?`, `quot`, `integer?`, `NaN?`, `gensym` | **trips** | works |
| `try` (any `try`, even one that throws nothing: `try-runtime`), `ex-info` | **trips** | works |
| a name declared with no body anywhere in the corpus — THE LINK binds every by-name site to the name-throwing stub DIRECT/throw-2 (the former example: `vs.core/strict-equal?`, core.vs `declare` only until 2026-11-09 — MEASURED on pair 2f21adcad000bcca: a program's `(undefined? 1)` → `RUN-TRIP form 0 vs.core/strict-equal?`, the builder's packed `cons` → vs-seq → `X 2 0 1425 vs.core/strict-equal?` rc 75. Since 2026-11-09 it has a 2-arity body calling the ground row `rt-ident?`, which binds from a member, so it is no longer in this row: on the candidate builder `bfbf1d2b221250a6` a program's `(strict-equal? 1 1)` and a member's `(keyword-identical? :a :a)` both answer) | **trips** | **trips** |
| `number?` of a number, `swap!`, `conj` onto a list | **crashes** (wasm trap) | works |
| `str` of a symbol | keeps the symbol's 0x01 tag | the name |
| `vector?` of a vector form (`vs.form-runtime/makeVector`, `cu/vec-form`) | false | true |
| `vs.form-runtime/formNth` / `formCount` of a list form, a vector form or a vector; `isVector` of a vector form | same | same |
| `vs.form-runtime/formNth` of a core list (`list`) | garbage (`#object[]`) | not measured |
| `second` / `last` of a list, `nth` of a `jw/-v2` handle (`jw/-vnth` reads it), `vs.ir/js-number?` | crash | crash |
| `list?` of a FORM, `=` of two lists, `vs.reader-host/keyword` | wrong | wrong |
| `(nth form i nil)` past the end of a FORM (a vector's and a core list's answer nil) | throws (`nth: index out of bounds`) | throws |

## Cost

A compile frees nothing (`docs/architecture.md`, "Memory"), so what a member allocates per node is what a compile can
hold. MEASURED in a member (2026-10-05, the builder `16a239cd` with the case linked in by `toolchain/member-check`),
slab bytes per operation over 100,000–200,000 iterations, against the bare loop's:

| operation | bytes |
|---|---|
| a list form built on the accumulator (`cu/dsl-list6`, then `vs.form-runtime/formCount`) | ~90 (six elements) |
| `[]` · `(conj [] a)` · each further `conj` | ~800 · ~2,200 · ~2,000 |
| `[a]` · `[a b]` · `[a b c]` | ~1,400 · ~2,200 · ~3,700 |
| a map literal of three entries · a keyword lookup in one (`(:k m)`, `(get m :k)`) | ~13,000 · ~260 |
| `nth` · `first` of a list form | ~350 · ~270 |
| `vs.form-runtime/formNth` · `formCount` (a list form, a vector form or a vector) | ~0 · ~20 |
| `vs.form-runtime/makeVector` of a two-element accumulator (a vector form) | ~110 |
| `nth` of a vector · `=` of two symbols · `count` of a list form | ~10 · ~25 · ~25 |
| `vs.reader-host/sym` · `(vs.reader-host/sym (str "l" i) nil)` | ~100 · ~300 |
| `wb/wasm-buffer-byte` (one byte into a 'WBUF' record) | ~105 |

On the framing the UNI frame does for every root (`toolchain/member-check` over the backend and the encoder, a probe
framing every root of `neg_zero_parse_double_test.vs` until the 2 GiB slab ran out): the byte emitter 7,125 framings
(~0.29 MB a framing); the backend written with vectors, `[form mt]` pairs and map state 1,475 (~1.4 MB), with the
encoder 725 (~2.8 MB) — and the flipped builder could not compile `toolchain/core-minimal.vs` (529 forms, 565 MB through
the byte emitter) inside the slab. Written with list forms read by `formNth`, the backend alone runs 16,300 framings
(~0.13 MB) and with the encoder 6,950 (~0.29 MB): the byte emitter's cost.

## The idioms

| instead of | a member writes |
|---|---|
| `(list a b …)` | `(cu/dsl-list1 a)` … `(cu/dsl-list6 a b c d e f)`, `(cu/dsl-list0)` |
| `(apply list h xs)`, a list wider than six | `(cu/dsl-list* h xs)` (xs a list form or a vector), `cu/form-concat` |
| a vector as data: `[a b]`, an argument list, a row, a table | a list form: `(cu/dsl-list2 a b)` |
| a vector the DSL spells (a parameter list, a let's declarations) | a vector form: `(cu/vec-form xs)`, `(cu/acc-vec acc)` |
| `[form mt]` | `(cu/pair form mt)`, read by `cu/pair-form` / `cu/pair-mt` |
| `(nth f i)`, `(first f)`, `(count f)` of a list form | `(cu/form-nth f i)`, `(cu/form-nth f 0)`, `(cu/form-count f)` |
| `(nth f i nil)` | `(cu/form-nth-or f i nil)` |
| a map of state read per node | a list form with accessors (`(defn- st-mb [st] (cu/form-nth st 0))`) |
| `(mapv f (range n))`, `(mapv f (range a b))`, `(mapv f xs)` | `cu/form-range`, `cu/form-range-from`, `cu/form-map` |
| `(concat a b)`, `(conj xs x)`, `(repeat n x)` | `cu/form-concat`, `cu/form-conj`, `cu/form-repeat` |
| `(some f xs)`, `(every? f xs)` | `cu/form-some`, `cu/form-every?` |
| `(zipmap ks vs)` and `get` | keys and values in two list forms, `(cu/form-index-of ks k)` |
| a list built step by step | `(cu/acc)`, `(cu/acc+ a x)`, `(cu/acc-list a)` |
| `(gensym p)`, `(symbol n)`, `(symbol ns n)` | `(cu/fresh-label p)`, `(vs.reader-host/sym n nil)`, `(vs.reader-host/sym n ns)` |
| `(rest xs)` / `(empty? xs)` walks | an index loop over `cu/form-count` and `cu/form-nth` |
| `(list? f)`, `(vector? v)` of a vector form, `(namespace s)`, `(number? x)`, `(NaN? v)`, `(quot n d)` | `(cu/dsl-form? f)`, `(cu/vec-form? v)`, `(reader-symbol-ns s)`, a test by exclusion, `(= 1 (js-nan? v))`, `(bit-or (/ n d) 0)` |
| `try` / `ex-info` | no handler in a member: an error is `throw` of a plain value, or the caller's own gap (`vs.jit-wasm/emit-gap`) |

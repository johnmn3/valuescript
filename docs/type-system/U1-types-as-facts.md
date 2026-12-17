# Unit 1 — types as facts

Spec written 2026-12-11 (ET) from valuescript branch `claude/brave-babbage-fnyrq0` (main `73cc31ba0f2`; the branch head
read was `d3606f16dc5`). Every file, line and name below was read in that tree; anything not checked is marked
NOT VERIFIED. No time estimate is given (rule 19).

## 0. The unit in one paragraph

Unit 1 builds the shared type table that `docs/wave8-perf/P3-immediates.md` §5 specified and never built. On top of it,
it builds inference that gives every definition a type:

- Hindley–Milner, extended with type classes for the core protocols, keyword-map rows, occurrence typing for nil
  checks, and small tagged unions.
- `Any` with a recorded reason for anything it cannot type.

The types describe **one number model, Clojure's** (PLAN §9 point 8, decided 2026-12-11). The `{:vs/lang true}` JavaScript-number
model exists today and is described here as a fact about the tree (§1, §2.9). It is not a second mode the types carry.

Inference runs inside the analyzer, per root form, in THE SESSION. Each definition's summary is written into its record
as one `type` line, inside the record's digest, so the provenance rule covers it. Nothing reads the facts yet. The
correctness bar is that the pair built with the facts is byte-identical in code to the pair built without them.

The plan's row, verbatim (`docs/type-system/PLAN.md` §8):

> | 1 | **Types as facts.** The U1 type table (P3 §5.2's shape) and HM with classes, rows, occurrence typing, unions and `Any`, over every definition. Summaries are written into records. Nothing reads them yet | every corpus definition has a type, or `Any` with a reason. The pair built with the facts is byte-identical in code to the pair without them | none, by design: correctness only. Measure the compile-time cost against `t-edit` |

One more item comes from the phase-0 receipt, which assigns unit 1 a uniform shape-pass firing trace
(`docs/receipts/2026-12-11-type-system-phase0/README.md` §2: "A uniform firing trace for every pass is the first item
of unit 1"). It is step 1 below.

## 1. What exists today (read in the tree)

**The analyzer.** `src/vs/analyzer.vs` is `(ns vs.analyzer {:vs/lang true})` (line 27), 23,850 lines.
- `vs-analyze` (16363) is the entry point for one form. `vs-analyze-list` (6798) dispatches a list by its head. The shape
  passes fire in its first `let`, as non-nil rewrites (`ls` THE LINE SOURCE, `ua` THE UNSHARED CELL, `rv` THE VIEW IN
  FLIGHT, `rd` THE COUNTED RANGE, `iife`, `sr` SBV), and its `cond` analyzes the rewrite (6829–6835).
- The whole-form passes run in `auto-walk-analyze` (16324): KSR, F5 / C9, ZH and F1 (16327–16352).
- The analyzer never reads an analyzed node's fields: `grep '(\.-op '` over analyzer.vs finds nothing. Only `src/vs/ir.vs`
  reads them:
  - `vs-emit-ir-inner` (ir.vs:440) dispatches on `.-op` over the 27 analyzer ops: var local var-ref if throw set!
    js-await do recur vector set call map ns js-var new interop-prop interop js* def let letfn try loop quote literal fn.
  - A raw ANODE offset is turned into a view by `anode-view-or-self` (ir.vs:183).
  - The field names are read in ir.vs:93–436. For example, `call` has `.-fn` and `.-args`, `if` has
    `.-test .-then .-else`, `let` / `loop` have `.-bindings .-body`, a binding has `.-init`, `def` has `.-init .-meta`,
    `fn` has `.-multi .-arities .-body`, and `literal` has `.-value`.
  - `vs-emit-literal` (ir.vs:203) names the literal kinds: null true false bigint float int wide-int string kw char regex
    empty other.
  - The node layouts are in jit_wasm.vs: var `[id name]` (15035), local `[slot name]` (15045), def `[name nameId …]`
    (15005), and the binding / param records `[slot name init rest]` (15079–15110).
- Which names a call reaches is decided before the node is built. **Today two number models share the compiler**
  (`docs/semantics.md` §"Which namespaces get the language's model"): a user namespace gets Clojure's numbers, and a
  namespace marked `{:vs/lang true}` gets JavaScript's (a division is a double, 32-bit bit operations). The routing:
  - `num-core-name` (20339–20343) routes a user namespace's `+` to `vs.core/num-add` and the rest of the tower
    (`num-name` 20307, `num-arith-name` 20272).
  - `num-ns?` (20338) is false for a marked namespace. There a number operation keeps the language's own name and
    model; only the number predicates (`num-predicate-name`, 20320) route in both.
  - `num-literal-node` (357–367): in a user namespace, an integer token past i32 becomes a call to
    `vs.core/rt-lng-bits`, a float token a call to `vs.core/rt-dbl-bits`, and a token past a long a BIGINT
    (`rt-litkind`, program_runtime.vs:3496–3497). In a marked namespace every number token compiles as itself (P3 §1
    row B10: a second integer representation).
- **The type hints that exist today** are conversions, not types:
  - `primitive RETURN hints` (2492) and `primitive PARAMETER hints` (2536) wrap a body in `unchecked-long` / `long`
    casts.
  - `tag-sym-resolves?` (2194) resolves a collection literal's `:tag` metadata as a value, the way Clojure evaluates it.
  - `type-def-find` (19714) is the WIT interface's type-def lookup and is unrelated to a value type system.
- **The four existing trace switches:**
  - `VS_ESC_TRACE` (`esc-trace?` 5922–5926);
  - `VS_F5_TRACE` (`agg-trace!` 9384–9398);
  - `VS_PAR_TRACE` (8613);
  - `VS_ROW_TRACE` (10380).
- **The switch pattern** is an env var read once per process into an atom: `zh-on?` (12351, off only when `VS_ZH` is
  "0") and `sbv-on?` (959).
- **Compile-time state is held in atoms.** The registry precedent (`analyzer_scope.vs:222–231`): "The analyzer runs
  single-threaded at compile time and one compile is one process".

**The rung's types** (what the table replaces, in unit 2) are in `src/vs/jit_wasm.vs`:
- `w6-mt-long` is 0xF2 and `w6-mt-dbl` is 0xF3 (3433–3434), and `w5-rung-type?` is defined at 3435.
- Other codes the emitter already uses: 0xF0 `w6-mt-host` (13060), 0xF1 `w6-mt-host-f64` (13075), and 0xF4, THE
  DOUBLE DOOR's tree (6294).
- So the table's other ids must avoid 0xF0–0xF4.
- Lines containing `0xF2|0xF3`, comments included, MEASURED this session: jit_wasm.vs 158, wasm/backend.vs 71. Unit 2
  counts code lines only: 147 / 70.

**THE SESSION** (`src/vs/kernel/wasm/boot.vs`, a kernel port) calls the corpus by import:
- `compiler/vs.analyzer/vs-analyze` (import at 237). Stage 2 calls it at 15350–15354, and stage 3 calls
  `vs.ir/vs-emit-children` at 15368–15371.
- Rows are written by `ses_row ss <tag> a b c d e f <text>`:
  - `J <first record> 0 0 0 0 0 <template>` (15455–15466);
  - the stage times `T <id> <first root> <analyze us> <ir us> <emit us> <pages>` (15470–15474);
  - at `dump`, `A <id> <k> <count+64>` for every record, written BEFORE `pair_dump` grows its arena (16958–16985, with
    the MEASURED reason at 16963–16970: the eve family mint reached 31,921 of 32,768 pages).
- Row tags in use (`ses_row ss <n>` over boot.vs): A C D E H I J K L N P R S T U V W Y. Free: B F G M O Q X Z.
- `ses_install` (16536) reads the install bundle, `"VSRB" 1`:
  - tags 1, 2 and 8 are documented at 16524–16535; tag 10 (arity) is at 16679 and tag 9 (template) at 16687;
  - a tag unknown to it stops the read and is answered with an E row (`bad`, 16696–16700).

**The records** (`src/vs/toolchain/records.vs`, `vs.toolchain.records`, `{:vs/lang true}`):
- `record-text` (1886) writes, in this order: `vs-record 1`, `name`, `source`, `span`, `order`, `module`, `leaf`,
  `inline`, `link`, `layout`. `with-minter` (1905) then adds `minter`.
- `read-record` (294) reads by line prefix and steps over any line it does not know.
- `provenance` (197) is `["layout " "minter " "order "]`: the lines `record-digest` (216) leaves out. Every other line is
  inside the digest a dependent's `built/<dep>@<digest12>` stamp names (`stamp-digest` 580, `check*` 680–831).
- `units-of` (1557) reads THE SESSION's rows:
  - `Y` (1568) and `J` (1569) are keyed by the unit's first record;
  - `:inline` is attached at 1696;
  - `parse-rows` (1338) keeps only `row-tags` (1336): `V C N T D K Y E I S R J A`.
- `bundle` (1037) writes THE INSTALL's input; tag 10 is at 1067.
- `vs.toolchain.session` builds the bundle's cache key from the fresh set's record digests (`bundle-key`, session.vs:627).
  It adds tag 9 only when the builder's `.names` sidecar shows its boot reads tag 9 (`builder-templates?`, 633;
  `bundle-path`'s `-t` suffix, 647).
- `answer-rows` (session.vs:772) keeps every line of a request.
- `records.vs` and `session.vs` are rows of `src/vs/main/front.sources`. So an edit to either reaches `vs build` only
  through a new front seed and packs (CLAUDE.md, "Main moves only with its packs and a current front seed").

**The corpus and its records**, MEASURED this session with `grep -rlx 'source src/vs/<file>' records` over the
thirteen corpus files (`docs/build.md:171–173`): 7,652 definition records. By namespace:

| vs.core | vs.analyzer | vs.jit-wasm | vs.macros | vs.wasm.backend | vs.jit.runtime-abi | vs.wasm.encode | vs.analyzer-scope | vs.jit.wasm-builder | vs.reader | vs.ir | vs.jit.wasm-numtype | vs.compiler-utils |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 2,840 | 1,599 | 1,333 | 633 | 295 | 177 | 170 | 164 | 134 | 123 | 103 | 49 | 32 |

All thirteen corpus files carry `{:vs/lang true}` (MEASURED this session: `grep -c -m1 'vs/lang true'` answers 1 for
each). So today every corpus definition's number operations follow the JavaScript-number model, and §2.9 says what the
types say about them. PLAN §9 point 8 measured 711 tracked files with the marker in all.

The whole tree has 19,432 records. The kernel ports' records (`program_runtime.vs` 3,250, `boot.vs` 490) are not
corpus. They are the callees with no analyzable source, and their types come from the prelude (§2.4). Phase 0's census of
the most-called runtime leaves (`census-bare-leaves-top400.txt`: `values-equal` 3,299, `lookup-value` 2,408, `str` 1,359,
…) is the prelude's work list.

**What this unit replaces:** nothing, by design. The rung, `purity-infer` (`analyzer.vs:8837`) and the shape passes are
untouched. Units 2, 3 and 8 replace them.

## 2. Interfaces

Owner of every item below is unit 1. All of the inference and the table go in a new section of `src/vs/analyzer.vs`,
headed `;; ══ THE TYPE FACTS (type-system U1)`, with every name prefixed `ty-`. That prefix is unused today
(`grep -c '(defn ty-'` → 0). §7 Q1 has the reason this is analyzer.vs and not a new corpus file.

### 2.1 The type syntax (EDN, canonical text)

Types cross every boundary (the record line, the rows, the bundle, the tests) as **canonical text**. Inside the
analyzer they are plain vectors, strings and integers. Every public `ty-` function takes and answers text or numbers
that fit i32, never keywords. This is a build constraint, not a second model (§2.9): the `ty-` code is compiled inside
a marked namespace, and its callers (the tests, unit 2's emitter) may be user namespaces. Strings, vectors, small
integers and nil are known to cross that boundary in tests (`test/vs/source_loc_test.vs` compares `vs.ir` /
`vs.reader` answers with user literals). Keywords are NOT VERIFIED to cross it.

```
T   ::= G | V | C | F | U | A | :none
G   ::= :nil :boolean :long :double :ratio :bigint :bigdec :char :string :keyword :symbol :regex :var :uuid :inst
V   ::= t<n>                                  ; a type variable, n ≥ 0
C   ::= [:vec T] | [:list T] | [:seq T] | [:lazy T] | [:range T] | [:set T] | [:sorted-set T]
      | [:map T T] | [:sorted-map T T] | [:tuple T…] | [:named {K T …}]
      | [:atom T] | [:volatile T] | [:array T] | [:struct "ns/Name"]
K   ::= a keyword literal (a map key in :named, never a type)
F   ::= [:fn Ar Ar…]      Ar ::= [[T…] T] | [[T… & T] T]     ; & T: the rest arguments' element type
U   ::= [:or T T …]       ; 2–4 members, none an :or, :none or :any
A   ::= [:any Why]
Why ::= :eval | :apply-unknown | :multimethod | :macro | :set! | :call-any | :union-width | :loop-widen
      | :recursive-type | :ambiguous
      | [:with-redefs "ns/v"] | [:dynamic "ns/v"] | [:no-summary "ns/v"] | [:interop "member"]
      | [:open-protocol "ns/P"] | [:arity "ns/f" n] | [:no-instance :Class "T-text"] | [:refused "message"]
S   ::= T | [:all [V…] [Q…] T]                ; a scheme: quantified variables, predicates, body
Q   ::= [:Num T] | [:Counted T] | [:Seqable T T] | [:Reducible T T] | [:Associative T T T]
      | [:Arith Op T T T] | [:Join T T T] | [:Conj T T T]
      | [:Get T Key T] | [:Assoc T Key T T] | [:Dissoc T Key T]
      | [:Call "ns/name" [T…] T]               ; session-internal only: never in a written line (§2.6)
Op  ::= :add :sub :mul :div :quot :rem :mod :max :min :inc :dec :neg
Key ::= [:key :k] | T                          ; a literal key, or the key's type
```

- `:none` is the empty type, the type of `throw` and `recur`. It is the identity of join.
- `[:or :nil T]` is P3's `nil-or T`.

**What a predicate means.** A predicate's last position is its output. The inputs determine the output: a functional
dependency, solved from the instance tables (§2.4) once the inputs are ground. This is HM(X) with qualified types
(PLAN §4's table).

**Rows.** A literal keyword map is a closed row, `[:named {…}]`. Row polymorphism over a parameter is carried by the
`:Get`, `:Assoc` and `:Dissoc` predicates, in the style of Gaster and Jones's predicates for extensible records, and not
by Rémy row variables. §7 Q3 has the reason: Clojure reads a missing key as nil.

**Canonical text** (what `ty-text` prints and every summary is):
- One space between items; no other whitespace.
- `:or` members are flattened, deduplicated and sorted by their own canonical text, bytewise.
- `:named` keys are sorted by name, bytewise.
- Strings are EDN strings with only `\"` and `\\` escaped.
- A scheme with no quantified variable is printed as its body (no `[:all [] [] …]`).
- Variables are renamed `t0, t1, …` in order of first occurrence, walking the body left to right. Then any variable that
  occurs only in predicates is numbered next, taking the predicates in the bytewise order of their text with unnamed
  variables printed as `?`. The predicates are then sorted by final text and deduplicated.
- The same type always prints the same bytes. This is what makes a summary deterministic (§3 step 5).

### 2.2 THE TYPE TABLE (P3 §5.2's shape)

Each entry has the fields of P3 §5.2, in this order:

```
id  name  in-flight  flat  persistent  tag  box  unbox  view  eq
```

| type | `id` | `in-flight` (wasm valtype bytes) | `flat` `[[offset width kind]…]` | `tag` |
| --- | --- | --- | --- | --- |
| `:long` | 0xF2 (kept) | `[0x7e]` | `[[0 8 ":long"]]` | nil |
| `:double` | 0xF3 (kept) | `[0x7c]` | `[[0 8 ":double"]]` | nil |
| `:boolean` | 0x101 | `[0x7f]` | `[[0 1 ":boolean"]]` | nil |
| `:char` | 0x102 | `[0x7f]` | `[[0 4 ":char"]]` | nil |
| `:keyword` | 0x103 | `[0x7f]` | `[[0 4 ":keyword"]]` | nil |
| `[:or :nil T]` | 0x104 | `[0x7f] ++ T.in-flight` | `[[0 1 "tag"]] ++ T.flat shifted by 1` | 0 |
| `[:or T U …]` | 0x105 | `[0x7f]` + payload (below) | `[[0 1 "tag"] [1 w "<the union's text>"]]`, w the widest member's flat width | 0 |
| `[:tuple T…]` | 0x106 | concatenation of each `T.in-flight` | each `T.flat`, packed in order | nil |
| `[:named {k T…}]` | 0x107 | concatenation, keys in canonical (sorted) order | packed in that order | nil |
| `[:struct "ns/N"]` | 0x108 | the field types' concatenation in declaration order, when the env holds its schema; else `[0x7f]` | the struct value's field offsets | nil |
| `:string` (a run) | 0x109 | `[0x7f 0x7f]` (address, length) | `[[0 4 "addr"] [4 4 "len"]]` | nil |
| any other type, and `[:any …]` | 0x100 | `[0x7f]` (a handle) | `[[0 4 "handle"]]` | nil |

- The non-rung ids start at 0x100, above every byte code the emitter uses (0x7c–0x7f, 0xF0–0xF4).
- **A union's payload slots.** Take the members in canonical order. Each takes its own valtypes, reusing an earlier slot
  of the same valtype that it has not already used. So `[:or :boolean :char]` is `[0x7f 0x7f]` (tag, shared i32), and
  `[:or :double :long]` is `[0x7f 0x7c 0x7e]`.
- The other fields hold the names of the routines that exist today, as strings, or nil where none exists yet. Unit 2
  binds them to emitter routines.
  - `persistent` is the block kind P3 §5.2 names. For example, for `:long`: "raw below 65,536 / INT32 / LONG".
  - `unbox` is the edge test: `$i32p` for `:long` (`program_runtime.vs:301` `kernel/ec_i32p :as i32p`), and "FLOAT64
    type key" for `:double`.
  - `box` for `:long` is "r.bi, else vs.core/rt-lng-bits" (jit_wasm.vs:3430–3431), and for `:double` "r.bf then
    vs.core/num-double".
  - `view` and `eq` are nil in unit 1.
- **Join**, P3 §5.2's "Joins" as types:
  - equal types join to themselves;
  - `:none ⊔ T = T`, and `[:any r] ⊔ T = [:any r]`;
  - the same collection constructor joins pointwise (covariant, because values are immutable);
  - tuples of one length join pointwise; tuples of different lengths, or a tuple with a `:vec`, give `[:vec <join of
    all elements>]`;
  - two `:named` with equal key sets join pointwise; with different key sets, `[:map :keyword <join of values>]`;
  - everything else is the union. A union past four members is `[:any :union-width]`.
  - `long ⊔ double` is `[:or :double :long]`. Arithmetic results come from `:Arith`, never from join, so P3's "double
    only where the rung folds it" is the arithmetic table's answer, not join's.

Functions (all in `vs.analyzer`):

```clojure
(ty-read s)            ;; text -> term, or nil when s is not in the grammar. Never throws
(ty-text t)            ;; term -> canonical text
(ty-canon s)           ;; (ty-text (ty-read s)), or nil
(ty-id s)              ;; text -> the table id
(ty-long? id) (ty-double? id) (ty-scalar? id)   ;; unit 2's predicates; ty-scalar? is today's w5-rung-type?
(ty-in-flight s)       ;; text -> vector of valtype bytes
(ty-entry-get s field) ;; field ∈ "id" "name" "in-flight" "flat" "persistent" "tag" "box" "unbox" "view" "eq"
(ty-join a b)          ;; text × text -> text
```

### 2.3 Inference: the functions

```clojure
(ty-infer-src src)          ;; a whole source text -> [[name text] …] in definition order, closed (§2.6). For tests:
                            ;; a fresh env, read + analyze each form as source_loc_test.vs drives it, infer each root,
                            ;; close. Ignores VS_TYPES. Never throws: a form it cannot read or analyze is skipped and
                            ;; named in a [name "[:any [:refused \"…\"]]"] entry
(ty-of-src src name)        ;; the text for one name of (ty-infer-src src), or nil
(ty-arm! on)                ;; THE SESSION arms inference (§2.5). Default disarmed: no compile outside a session pays
(ty-on?)                    ;; armed, and VS_TYPES is not "0" (read once, the zh-on? pattern; on by default)
(ty-infer-root! node nsc)   ;; infer one analyzed root and store its definitions' entries in the session env -> the
                            ;; count of definitions summarized (0 when off). Catches everything: a throw inside it
                            ;; records [:any [:refused "<message>"]] for the root's definitions and answers their count
(ty-summary name)           ;; the env's current text for a qualified name, or nil (units 2 and 4 read this)
(ty-slot-types name arity)  ;; the frame facts of the last root inferred: one text per slot of that arity's frame (units
                            ;; 2 and 5), "[:any …]" where none; arity is the param count, -1 for the variadic arm
(ty-install! name text)     ;; a summary read from the bundle (§2.6), not re-inferred
(ty-close!)                 ;; re-solve every session definition in SCC order with final callee summaries (§2.7)
(ty-dump-rows)              ;; after ty-close!: a vector of "<name> <text>" strings, sorted by name, for every
                            ;; definition inferred in this session (not the installed ones)
(ty-rules)                  ;; the inference rules as data for unit 6: [[rule-id premises-text conclusion-text] …]
(ty-anode-shape node)       ;; an analyzed node as text (op tree, names, slots, literal kinds): VS_TYPES_TRACE and tests
```

**The session env** is one analyzer atom, `ty-env`, holding a persistent map from name to entry:

```
{:text <current solution> :cs <constraint set, callee calls symbolic> :src :session|:installed}
```

It follows the precedent of `ns-registry` (`analyzer_scope.vs:231`) for lifetime and threading: compile-time state of
a single-threaded compile. NOT VERIFIED by a run: that the atom's value survives a request's tally scope (`ses_toss`)
as `ns-registry`'s does. The probe pair checks it (§3 step 7).

**Flags:**
- Inference is on by default; `VS_TYPES=0` turns it off (the A/B arm of the done bar). It shipped off from
  29185682d88 (John 2026-12-15: "Ship it off") while the solver's loops were slow: on pair f4844467aedb4fbc
  jit_wasm.vs's first 500 forms took 881 s on and 47 s off in one session, vs.jit-wasm/w5-rung-test? alone 558 s in the
  analyze stage. MEASURED 2026-12-15 on pair 6bd617d7716f9322: 56.8 s on, 53.7 s off (+5.8%), and w5-rung-test?
  14.7 ms of inference; the receipt is `docs/receipts/2026-12-15-u1-fast.md`. On landing #18's base, pair
  28b691f4faf59c0e (2026-12-16, five runs an arm): 63.3 s on, 61.8 s off (+2.5%; medians +2.9%).
- `VS_TYPES_TRACE=1` prints `VS_TYPES_TRACE <name> <text> <us>` per definition, on stdout as the other traces do.
- `VS_PASS_TRACE=1` (§2.8).

### 2.4 The prelude and the instance tables

`ty-prelude` is a def in the same section: a vector of `["<name>" "<scheme text>"]` pairs. It is parsed once, on first
use, into a map keyed by the analyzed var node's `.-name` exactly as the node holds it. It types the names that have no
record and no analyzable source:
- the kernel ports' exports (e.g. `vs.core/rt-vcount`, `program_runtime.vs:30751`);
- the tower names a user namespace's number operations reach (`vs.core/num-add`, … from `num-core-name`), and the
  literal constructors `vs.core/rt-lng-bits` (`:long`) and `vs.core/rt-dbl-bits` (`:double`);
- the runtime leaves the corpus's calls reach (`values-equal`, `less-than`, `greater-or-equal`, `js-nth`, `form-count`,
  …; phase 0's `census-bare-leaves-top400.txt`). A leaf whose answer is a boolean, a collection or a string is typed as
  such. Leaves are typed under Clojure's numbers only (§2.9);
- the special callees: `eval`, `load-string`, `apply`, `with-redefs-fn`.

Entries are declared, not inferred. Unit 6 checks them. Examples, in the grammar of §2.1:

```
"vs.core/num-add"  "[:all [t0 t1 t2] [[:Arith :add t0 t1 t2]] [:fn [[t0 t1] t2]]]"
"vs.core/num-div"  "[:all [t0 t1 t2] [[:Arith :div t0 t1 t2]] [:fn [[t0 t1] t2]]]"
"vs.core/rt-vcount" "[:all [t0] [[:Counted t0]] [:fn [[t0] :long]]]"
```

The full list is step 3's census output: every distinct `.-name` the corpus's walk meets with no record, no prelude
entry and no session definition.

**Instance tables** (`ty-instances`), one per predicate, as text rows. The first rows:

- `:Arith`, from P3 §5.1 (measured there on the JVM and VS). It is written for Clojure's numbers only. There is no
  second table for the marked namespaces (PLAN §9 point 8; §2.9):
  - `+ - * inc dec neg` of `:long :long` is `:long`: they are the wasm `i64` instructions and wrap (PLAN §3a), so the
    type is stable; a named checked function throws instead.
  - Any `:double` operand gives `:double`.
  - `:ratio` with `:ratio` or `:long` gives `[:or :bigint :ratio]`.
  - `:div` of `:long :long` is `[:or :long :ratio]`.
  - `:max` / `:min` of `:long :double` is `[:or :double :long]`, and of two longs `:long`.
  - `:quot :rem :mod` give `:long` of longs, `:double` if either operand is a double.
  - Unions distribute: the output is the join over the members.
  - A non-number input gives the output `[:any [:no-instance :Num "<T>"]]`.
- `:Counted`: `:nil`, every collection constructor, `:string`, `:tuple`, `:named`.
- `:Seqable t e`:
  - `[:vec e]`, `[:list e]`, `[:seq e]`, `[:lazy e]`, `[:set e]` and `[:range e]` give `e`;
  - `[:map k v]` gives `[:tuple k v]`, and so does a `:named` (key `:keyword`);
  - `:string` gives `:char` (Clojure's chars; in a marked namespace see §2.9), and `:nil` gives `:none`.
- `:Conj`: `[:vec e] x → [:vec e⊔x]`; `[:tuple …] x → [:vec …⊔x]`; `[:list e] x → [:list e⊔x]`; `:nil x → [:list x]`;
  `[:set e]`; `[:map k v] [:tuple k' v'] → [:map k⊔k' v⊔v']`.
- `:Get m key r`:
  - a `:named` with a literal key it has gives that field's type; a literal key it lacks gives `:nil`;
  - a non-literal key gives `[:or :nil <join of fields>]`;
  - `[:map k v]` gives `[:or :nil v]`; `[:vec e]` or a tuple with a `:long` key gives `[:or :nil e]`;
  - `:nil` gives `:nil`.
- `:Assoc` / `:Dissoc` with a literal key on `:named` add, replace or remove the field. Otherwise they give `[:map …]`.
- `:Join a b r`: r is the join of §2.2.

A predicate whose inputs are ground and which has no instance gives `[:any [:no-instance :<Class> "<T>"]]` as its
output. It is never an error. A variable inside `<T>` is named by its position (`t0`, `t1` …), never by the solver's
counter: the counter's value differs from one inference of a root to the next, and the text is in the record's type line.

### 2.5 THE SESSION hooks (a kernel port: `src/vs/kernel/wasm/boot.vs`)

1. **Imports**, beside 237–242: `compiler/vs.analyzer/ty-arm! [:i32]`, `ty-infer-root! [:i32 :i32]`,
   `ty-install! [:i32 :i32]`, `ty-close! []` and `ty-dump-rows []`. Each is a driver → corpus edge, the same kind as
   `ses-load-now?`, so no new upcall arises (CLAUDE.md, "The kernel's imports are layered").
2. **Session start** (`session`, 16712–16722): `(compiler/vs.analyzer/ty-arm! 1)` after the analyzer's scope and ns
   context are made.
3. **Stage 2**, after `vs-analyze` answers `pnode` (15350–15354), inside the stage-2 timing so the `T` row's analyze
   field includes it: `(wasm/drop (compiler/vs.analyzer/ty-infer-root! pnode (wasm/i32-load ss :offset 1404)))`. It goes
   outside the stage's `try-table`, because `ty-infer-root!` never throws and must never turn a compile into an E row.
4. **`ses_install`, tag 11** (beside tags 9 and 10, 16679–16695):
   - the format is `tag 11 · namelen · name · textlen · text`;
   - the name is read as tag 9 reads its name (`kernel/string_intern`);
   - the text is made by program-runtime's `leg!stext`: `kernel/string_intern` up to 10,216 B, and past that one leaf
     (`$leaf_of_buf`), held for the run as an interned leaf is (`tally_permanent`). *Resolved 2026-12-16 (u7):*
     `kernel/string_intern` answers -1 past 10,216 B, because `string_create` has no class past 10,240 B
     (string.vs:19–22). The install handed that -1 to `ty-install!` as the text, and the first read threw "block 000… is
     a block by content this slab does not hold". MEASURED on pair a0388bd6 (#19): every harvest threw at `inst`. 32 of
     the bundle's 13,337 summaries are past 10,216 B (max 65,498), `eve.atom/jlog-checkpoint!` the first; a synthetic
     summary installed at 10,216 B and threw at 10,217 B;
   - then `(compiler/vs.analyzer/ty-install! name text)`.
5. **`dump`** (16958), right after the `A` rows and before `ses_pub` / `pair_dump`, under the same rule as the A rows
   (everything that allocates runs before the arena):
   - `(compiler/vs.analyzer/ty-close!)`;
   - then, for each string `s` of `(ty-dump-rows)`, `(ses_row ss 70 id 0 0 0 0 0 s)`, which writes
     `F <id> 0 0 0 0 0 <name> <text>`.

### 2.6 The record line, the rows and the bundle (`src/vs/toolchain/records.vs`, `src/vs/toolchain/session.vs`)

**The record line.** There is one line per definition record, written by `record-text` after the `inline` lines and
before `link` / `layout`:

```
type 1 <canonical scheme text>
```

For example:

```
type 1 [:all [t0 t1 t2] [[:Arith :add t0 t1 t2]] [:fn [[t0 t1] t2]]]
```

- `1` is the syntax version of §2.1. A later version is a new number, and a reader treats an unknown version as no line.
- A written line is always closed: no `[:Call …]` predicate (§2.7).
- No line is written for a closure record (`clo-…`), a rest arm (`\x01va…`), a `_top/` record or a kernel-port record.
- Units 3, 4 and 7 add their own lines (`effect`, `caps`, `cost`, … per their specs) after this one. Each unit owns its
  line.

**Provenance.** The `type` line is NOT added to `provenance` (records.vs:197). It is inside `record-digest`, so the
digest every dependent's `built/` stamp names covers it. A definition's summary is a function of its source and its
callees' summaries. A callee's summary is in the callee's digest, and the caller already stamps the callee as a var
dependency. So:
- a changed callee type marks the caller stale;
- `vs build` recompiles it, and with it re-infers it;
- a recompile whose code and type are both unchanged keeps the cutoff ("A recompiled record whose output digest is
  unchanged stops the propagation", `docs/procedure.md` §1 step 5).

No new stamp kind is needed. This answers unit 2's assumed "stamp over the callee's summary line"
(`U2-unboxing.md` §2.2 (b)).

**records.vs changes** (owner unit 1):
- `row-tags` (1336) gains `"F"`.
- `units-of` (1557) collects `F` rows into `:tys` (name → text). The name is field 7 up to its first space, and the text
  is the rest. Beside 1696, `(swap! u assoc :type (get tys (:name @u)))`.
- `record-text` (1886) takes `type` and writes the line.
- `read-record` (294) answers `:type`, the text after `type 1 `. It adds the prefix test `c` = 116 `t`, `c2` = 121 `y`
  to its by-first-bytes dispatch.
- New public `(type-line text)` → `"type 1 " text`, and `(type-row-entry row)` → `[name text]` for an `F` row line, or
  nil.
- `bundle` (1037) writes a TYPE TABLE: one tag 11 entry for **every** record of the tree with a `type` line, after the
  install entries. Why every record and not only the fresh set: a summary must not depend on which records a session
  happened to install. A harvest of one form and a whole-file mint must write the same bytes (the by-form build's check,
  `docs/procedure.md` §1 step 5).
- New verb `types` (the records tool, `toolchain/records.vs`, and `(types-census vsdir root corpus-only)`):
  - prints `RECORDS-TYPES: definitions <n> · typed <t> · any <a> · missing <m>`, then one
    `RECORDS-TYPES-WHY <reason-head> <count>` line per Any reason;
  - exits 1 when `missing` > 0 among the records whose source is a corpus file.

**session.vs changes:**
- `bundle-key` (627) also hashes the type table: `<name>\0<text>\n` per typed record, sorted by name.
- A new `builder-types?` (the `builder-templates?` pattern, 633) reads the builder's `.names` sidecar for the
  `ty-install!` import. NOT VERIFIED: how the sidecar spells a corpus function's name.
- `bundle-path` gets a `-y` suffix. A builder whose boot does not read tag 11 gets no tag 11, because `ses_install`
  would refuse the unknown tag (boot.vs:16696).
- *Added 2026-12-16 (u7):* `builder-long-texts?` reads the `.names` sidecar for `program/leg!stext`, and
  `type-limit` answers nil for such a builder, else 10,216. The bundle carries only texts within the limit (`bundle`'s
  `:type-limit`). `bundle-key` names the limit (`type-limit <n>\n`) and still hashes every text, so the key and the
  writer read the same texts. A builder without `leg!stext` (every pair through #19) gets no summary past 10,216 B, and
  callers of those definitions infer `[:any [:no-summary <name>]]`. Once a builder of record carries `leg!stext`, the
  limit turns itself off.

`toolchain/records.py` is not updated. It is no step of the procedure (`docs/procedure.md` §1 step 1: "no Python or
bash records tool is a step of this procedure"), and CLAUDE.md is removing the Python.

### 2.7 The algorithm

**Units of inference.** A root's analyzed node yields its definitions: every `def` node at the top, through `do`. Each
is named by the def's `.-name`, qualified with `(vs.analyzer-scope/nsc-name nsc)` when it is not already qualified.
NOT VERIFIED: whether `.-name` is qualified.

The call-graph nodes are **arities**: `ns/f/1`, `ns/f/2`, `ns/f/&`, plus one node per non-fn def. Treating each arity as
its own node is what lets a 1-arity that calls the 2-arity instantiate the 2-arity's generalized scheme instead of
pinning its parameters (see `ma` in §4).

**Constraint generation**, one judgment per op (Γ maps a local's `.-slot` to a type; NOT VERIFIED: whether a captured
local's node carries the outer slot, read `scope-closed-over` before coding):

| op | type, and the constraints it adds |
| --- | --- |
| `literal` | by kind: null `:nil`, true / false `:boolean`, int `:long`, bigint `:bigint`, float `:double`, string `:string`, kw `:keyword`, char `:char`, regex `:regex`; empty → the empty collection's constructor; other → `[:any [:refused "literal"]]`. In a user namespace a wide integer or a float token is not a literal node but a call to `vs.core/rt-lng-bits` / `rt-dbl-bits` (`num-literal-node` 357–367), typed `:long` / `:double` by the prelude. |
| `local` | Γ(slot) |
| `var` | a member of the current SCC: its monomorphic variable. A session or installed definition: a fresh `[:Call name …]` at a call head, or its instantiated scheme in value position. The prelude: an instantiated scheme. A `^:dynamic` def: `[:any [:dynamic name]]`. Else `[:any [:no-summary name]]` |
| `var-ref` | `:var` |
| `if` | the test, then the branches under the refined Γ (occurrence typing, below); a fresh r with `[:Join then else r]` |
| `do` | the last form's type |
| `let` | each init bound to its slot. A `fn`-literal init is generalized when its predicates mention no free variable of Γ (let-polymorphism; the value restriction) |
| `loop` | each binding a fresh v with `[:Join init v' v]`, where each `recur` feed joins into v'. The cycle is solved by iteration (below) |
| `recur`, `throw` | `:none`; recur's arguments feed the enclosing loop or arity |
| `fn` | each arity: params fresh, and a rest param `[:or :nil [:seq s]]` with s fresh. The arity's type is `[[P…] R]` or `[[P… & s] R]`, and the fn's is `[:fn …]`. The self name is monomorphic. `recur` in an arity feeds the params like a loop |
| `call` | below |
| `vector` | `[:tuple T…]`; `set` gives `[:set <join>]`; `map` gives `[:named {…}]` when every key is a keyword literal, else `[:map <join keys> <join vals>]` |
| `try` | `[:Join body catches]`; `finally` is typed for its predicates and dropped |
| `set!` | `[:any :set!]`; `interop`, `interop-prop`, `new`, `js*`, `js-var`, `js-await` give `[:any [:interop "<member or class>"]]` |
| `quote` | the datum's type (a symbol `:symbol`, a list `[:list <join>]`, …) |
| `def` | `:var`, and the def's summary is the init's type; `ns` gives `:nil`; `letfn` gives one SCC of its fns |

**Calls.** The head decides the rule:
1. A callee with a scheme or a `[:fn …]` type selects its arity by argument count: an exact fixed arity, else a variadic
   arity whose fixed count is ≤ the argument count, with the extra arguments joined into its rest element. With no such
   arity, the result is `[:any [:arity name n]]`.
2. A keyword-literal head, `(:k m)` or `(:k m d)`, gives `[:Get m [:key :k] r]`, and with a default the join with d.
   `get` with a keyword literal is the same rule.
3. A variable head t gets `t := [:fn [[A…] r]]`.
4. An `[:any …]` head gives `[:any :call-any]`.
5. The special heads:
   - `eval` and `load-string` give `[:any :eval]`.
   - `apply` over a `:tuple` last argument is rule 1 with the spread arguments; otherwise `[:any :apply-unknown]`.
   - `with-redefs-fn` (the expansion `with-redefs` has, `macros.vs:1332–1341`) types its thunk's body with every var
     named in its map at `[:any [:with-redefs "ns/v"]]`, and answers the thunk's result.
   - A protocol method gives `[:any [:open-protocol "ns/P"]]`, and a multimethod `[:any :multimethod]`. Their defs are
     recognized from their expansions: defprotocol is handled at `analyzer.vs:1648`, and defmulti expands through
     `vs.macros/expand-defmulti`, `macros.vs:9187`. NOT VERIFIED how a method's def node is marked.
   - A `defmacro` definition is `[:any :macro]`.

**Occurrence typing**, when the test's argument is a `local` node:
- `x` as the test: the then branch has `x` minus `:nil`; the else branch has `x` met with `:nil ∪ :boolean`, which is
  `:none` when x has neither.
- `(nil? x)` gives `:nil` / minus `:nil`. `(some? x)` and `(seq x)` give minus `:nil` in the then branch. `(not t)` swaps
  the branches.
- The type predicates narrow a union to its members: number?, integer?, int?, double?, float?, string?, keyword?,
  symbol?, map?, vector?, boolean?, char?.
- **A variable t tested for nil** is split once: `t := [:or :nil t']`, with t' fresh.
- `if-let`, `when-let`, `and` and `when` expand to `let` + `if` on a local, so they need no rule of their own.

**Unification:**
- Standard, with an occurs check; an occurs-check failure binds `[:any :recursive-type]`.
- Two distinct ground types do not fail. The consuming predicate's output becomes `[:any [:no-instance …]]`.
- Any absorbs: a variable unified with `[:any r]` becomes `[:any r]`.
- `[:or :nil t']` against A: A `:nil` leaves t' free; A `[:or :nil B]` gives t' = B; any other A gives t' = A.

**Solving.**
- A worklist fires a predicate when its inputs are ground, and unifies its output. A join with `[:any r]` on a side
  fires at once: Any is the join's answer whatever the other side becomes.
- `:none` in, `:none` out: dead code stays dead.
- A cycle (a loop's carry, recursion through `:Join` and `:Arith`) iterates from `:none` until it is stable, at most 4
  sweeps, and otherwise binds `[:any :loop-widen]`. Join and the instance tables are monotone on this lattice, with
  `[:any …]` its top. The rule runs one component at a time: the pending predicates' dependency graph is cut into
  strongly connected components, makers first, and a component that reads no variable made outside itself is
  iterated alone. A chain that waits on a parameter therefore leaves the closed loops beside it solvable.
  An iteration is a sweep: the members fire in predicate order, each reading what the sweep has already answered
  (chaotic iteration; the least fixpoint is the same), so a chain of joins settles in one sweep where rounds that
  read only the round before need one round a link. A member whose output is `[:or :nil t']` answers t' by the
  unification rule above.
- **Improvement:** two pending predicates equal but for their outputs get one output, since a predicate's output is
  a function of its other positions (the functional-dependency improvement rule of qualified types).
- **Ground calls:** after a call's arguments are unified, a scheme variable that no argument determined and no
  predicate outputs is bound to `:none`, when every argument type is ground (no value of it can arrive). This is how
  `(safe-inc nil)` answers `:long` (§4). The rule is a soundness obligation of unit 6, listed in `ty-rules`.

**Generalization**, at the end of each SCC:
- Quantify every free variable not free in Γ.
- Drop a predicate none of whose variables occurs in the body or in Γ.
- A predicate with an output, one of whose input variables the body lacks and no remaining predicate outputs, binds
  its output to `[:any :ambiguous]`: no caller can bind that variable, so the predicate fires in no instantiation.
  The predicates left reading only such outputs follow. This is the ambiguity test of qualified types with
  functional dependencies (Jones, ESOP 2000), each predicate's inputs → output as its dependency; it contains the
  case where the variable occurs nowhere else.
- **Live predicates** (`VS_TYPES_LIVE=1`; off by default, and off under `VS_TYPES_EXACT=1`). A caller copies every
  pending predicate of a callee's summary and solves it again, so a summary's size is every caller's cost. Two rules cut
  it, and neither moves a body:
  - a predicate is kept only where firing it can change the body: the body's variables' makers, what those read, every
    predicate whose output is more than a bare variable or is made twice (fired, its answer meets something), and every
    pending call. The rest bind an output nothing reads; a check with no output (`Counted`, `Num`) is among them.
    A predicate whose output is already ground stays too. Fired, it binds nothing, but the improvement rule gives its
    output to a caller's predicate over the same inputs: `(defn low [a b] (bit-and (+ a b) 255))` keeps
    `[:Arith :add a b :long]`, and a caller's own `(+ a b)` is `:long` through it (measured on pair
    `648309cec2926fa5`, default rules; dropping it would move that caller's body);
  - equal copies of one loop are one loop. The improvement rule cannot see them, since each copy reads its own
    outputs. A variable that one predicate alone makes, that the body lacks and no pending call holds, is in every
    instantiation the least answer of its equations (the cycle rule iterates from `:none`), so two such variables
    with equal equations are one. The classes are found by partition refinement, as an automaton's states are
    minimized: start from the predicates' heads, split a class whose members' makers differ once each variable is
    read as its class, stop when nothing splits. A group of the close does this once, before its members' walks, with
    every member's type barred. A definition outside a group cuts first and merges among what the cut kept: a kept
    predicate reads only kept makers' outputs, so the kept variables' classes are the same either way.

  MEASURED 2026-12-15, dev-image session: `vs.analyzer/ty-ready-in?`'s summary 186 predicates → 11, and a one-line
  caller of it 1,260 ms → 97 ms; the engine's own first 240 definitions 12,054 predicates → 927 and 100.4 s of
  inference → 31.9 s (the second figure of each pair taken with other jobs on the box); analyzer.vs's first 744
  definitions 2,345 predicates → 478 at first inference and 600 → 301 closed; 0 of 984 bodies changed. A definition
  that calls a loop-carrying helper four times has the helper's 3-predicate summary, where it had 21.
  `test/vs/u1_live_test.vs` pins the rules.

  MEASURED 2026-12-16 on pairs (`648309cec2926fa5`, and `28b691f4faf59c0e` once the cut ran ahead of the merge; three
  arms, inference off, the default rules, live). No body differs from the default rules' over ir, reader, wasm/encode,
  wasm/backend and macros (1,347 definitions); 107 texts are shorter, their predicates 464 → 202.
  `src/vs/toolchain/meter.vs`'s 48 summaries hold 385 predicates where they held 1,718 (`inject` 12 for 402), and its
  inference costs 2.05 s where the default rules cost 3.66 s (analyze with inference off: 1.85 s). A one-line caller
  of `vs.analyzer/ty-ready-in?` spends 24.5 ms in analyze where the default spends 251.6 ms and inference off 7.9 ms
  (median of 60); the engine's own prefix is +15% over inference off where the default is +75%; the 500-form probe
  +1.9% where the default is +2.5%; the universe mint +3.8% where the default is +4.3% (`648309cec2926fa5`, each arm
  beside its own off arm). It stays off by default in this release (the coordinator, 2026-12-16 4:28 AM ET: "as
  types do"): its texts are not the default's, so turning it on is a re-stamp of every summary.
- `VS_TYPES_STAT=1` prints `VS_TYPES_STAT <name> fresh <n> inst <n> gz <n> pend <n> kept <n> cyc <n> cycn <n> solve
  <n> imp <n> impn <n> out <n>` per definition, on stdout beside the trace: variables made, predicates copied from
  callees' summaries, generalizations, the pending predicates the largest one read and how many the live cut kept,
  closed-set reads and the predicates they read, solves of an unsettled state, improvement passes and the predicates
  they read, the summary's predicates. It is what the cost is spent over: on the pairs above a definition's inference
  is about 1.5 ms a copied predicate under the default rules (`src/vs/toolchain/meter.vs`'s `inject`: 475 copied, 402 still
  pending at its end and in its summary, 818 ms; a one-line caller of `ty-ready-in?`: 186 copied, one pass of each
  kind, 270 ms), spread over the printer's two sorts, the cycle rule, the plain solve, improvement and the
  generalize passes. No one pass carries it; the number of pending predicates does.
- `VS_TYPES_EXACT=1` solves by the rules as first written (2026-12-14): a join waits for both sides, the cycle rule
  binds every cycle variable of the pending set at once in rounds that read only the round before, ambiguity is the occurs-nowhere-else case alone, and there
  is no improvement. Its summaries are byte-equal to that engine's; it is the instrument that shows a change to the
  solver moved no answer. MEASURED 2026-12-15, dev-image session, jit_wasm.vs forms 0–416 (390 definitions): the
  rules above leave 231 predicates in the summaries where the first rules left 2,862, the largest summary 4
  predicates; 292 texts are unchanged, 98 hold fewer predicates or a resolved loop.
- Then canonicalize (§2.1).

**Cross-root groups and the close.** Every call from a root to a definition outside its own SCC stays symbolic in the
root's constraint set, `[:Call "ns/name" [args] r]`. `ty-infer-root!` solves it eagerly against the env's current
summaries, which gives `ty-summary` an answer now, and stores the constraint set.

`ty-close!` builds the SCCs of the session's definitions over their `:Call` edges. It then re-solves each group, callees
first:
- installed summaries are instantiated;
- members of one group are monomorphic: their constraint sets are solved in one state, and each member is then
  generalized from that one settled state. Under the default rules the members share the states their generalizations
  reach (`ty-gz-trie`): a step is named by the predicates it keeps and the ones the ambiguity rule binds, and it leaves
  the pending predicates in the group state's own order, so two members that keep and bind the same predicates are in
  the same state after it. MEASURED 2026-12-15, dev-image session, analyzer.vs's first 744 definitions: the 29
  mutually recursive `eo-` walkers hold 725 pending predicates; their 19 different bodies keep 2 sets and bind one set
  of 20, so the group visits 5 states where it visited 36, the close takes 41.8 s where it took 104.4 s, and every
  closed text is byte-equal;
- a call to a name with no summary anywhere gives `[:any [:no-summary name]]`.

So a written line depends only on the definition's source (its constraint set) and its callees' final summaries. This
is what makes the harvest of one form and a full mint write the same line.

### 2.8 The pass-firing trace (phase 0 README §2)

`(pass-fire! pass)` records `<pass> <ns/def>`, where the def is the root's `f1-top-name` (`analyzer.vs:7417`), as
`auto-walk-analyze` computes `f1-walk-q` (16334–16338). It does so when armed by `(pass-trace-arm! on)` or by
`VS_PASS_TRACE=1`, which also prints `VS_PASS_TRACE <pass> <ns/def>`. `(pass-trace-take!)` answers the recorded vector
and empties it.

The pass ids and their hook points:

| id | hook point |
| --- | --- |
| `line-source` `esc` `view-in-flight` `counted-range` `iife` `sbv` | the non-nil `ls ua rv rd iife sr` arms, `vs-analyze-list` 6829–6835 |
| `ksr` `f5` `c9` `zh` `f1` | when the walk's answer is not its input, `auto-walk-analyze` 16327–16349 |
| `par` | 8691 |
| `rung` | when a frame takes `w5-rung-env`, jit_wasm.vs 3438 |
| `l21` `zh-sp` `view-in-frame` `f6-lin` `direct` `defer` | the passes of PLAN §1's table whose hook points were NOT VERIFIED here; the implementer greps each pass's rewrite site |

The trace reads only and changes no answer.

### 2.9 One number semantics, and the marker that is removed

**The rule** (PLAN §9 point 8; John, 2026-12-11: "No, we're not going to have a language where `{:vs/lang true}` is in
some place somewhere." · "We want Clojure/JVM number semantics though." · "we'll default to wasm number semantics, then
clojure number semantics, then cljs semantics"; PLAN §3a):
- The type system has one number model, PLAN §3a's: wasm's instruction where there is one, then Clojure's, then ClojureScript's. `:long :double :ratio :bigint :bigdec`, the `:Num` class
  and the `:Arith` table (§2.4) mean what PLAN §3a says they mean.
- The `{:vs/lang true}` marker and its JavaScript-number model are removed by unit N (PLAN §8). The types never describe
  that model and carry no reason for it. No unit 1 file carries the marker.
- **Order.** Unit 1's syntax, table, prelude and inference (steps 1–4) do not wait for unit N. Typing the corpus (the
  census, step 6's coverage, the done bar) runs once unit N has moved the corpus off the marker; until then a corpus
  site whose answer depends on the old model is not typed at all, and the census reports it as not yet typed, not as
  Any.

**The constraint this puts on building unit 1, until unit N lands.** `src/vs/analyzer.vs` is itself a marked namespace:
`(ns vs.analyzer {:vs/lang true})`, analyzer.vs:27. So is `src/vs/toolchain/records.vs` (records.vs:18). Unit 1's code is
compiled under the model it does not describe. Concretely:
- The `ty-` and `pass-` code uses only number operations whose answer is the same under both models: integer `+ - *`
  on small values, comparisons, `quot`, `count`. It uses no `/`, no bit operation past 32 bits and no integer past i32.
  The ids (≤ 0x109), widths, offsets and valtype bytes all fit i32.
- Text is compared and sorted **bytewise**, which is what a marked namespace's `count`, `subs` and `compare` see. That
  is why the canonical order of §2.1 is bytewise.
- The public functions take and answer text and small integers only (§2.1), so a user-namespace caller (every u1 test)
  reads the same values the analyzer wrote.
- Moving `vs.analyzer` off the marker is not a step of unit 1. If the analyzer moves under point 8's work first, these
  limits relax and nothing in the type grammar changes.

## 3. The work, in dependency order

Rule 22 applies. Steps 1–6 are edits, each unit-checked on the fast path where one exists. Step 7 is the one probe pair,
carrying all of them. Step 8 is the landing. The change list is frozen before step 7 starts.

0. **Measure first (rule 18).** Read §5's baselines on the current pair: the `t-edit` and `harvest-form` rows, the pages
   at a `dump`, and the bundle's bytes. Their absence turns no test green, and it sets every comparison of step 7.
1. **The pass-firing trace** (§2.8).
   - Files: `analyzer.vs`, and `jit_wasm.vs` for `rung`.
   - PROBE PAIR: an `analyzer.vs` change reaches the analyzer's own compile only through a probe pair
     (`docs/escape-analysis-ARCHAEOLOGY.md`, "Notes from building on it").
   - Turns `u1_pass_trace_test.vs` green on the step-7 pair. It runs the test-suite firing census of the phase 0 README
     §2.
2. **The type syntax and the table** (§2.1, §2.2): `ty-read`, `ty-text`, `ty-canon`, `ty-id`, the predicates,
   `ty-in-flight`, `ty-entry-get`, `ty-join`. These are pure functions.
   - File: `analyzer.vs`. PROBE PAIR.
   - Turns `u1_type_table_test.vs` green.
3. **The prelude and the instance tables** (§2.4).
   - Start from phase 0's bare-leaf census. Then extend by running `ty-infer-src` over each corpus file and the test
     suite with `VS_TYPES_TRACE=1`, collecting every `[:no-summary …]` name.
   - File: `analyzer.vs`. PROBE PAIR.
   - The census is the work list. A name left out stays an Any with its reason; it is never an error.
4. **The inference** (§2.3, §2.7): constraint generation over the 27 ops, the solver, occurrence typing, the
   arity-level SCCs, generalization, `ty-infer-src`, `ty-of-src`, `ty-rules`, `ty-anode-shape`.
   - File: `analyzer.vs`. PROBE PAIR.
   - Turns `u1_infer_test.vs` and `u1_any_reasons_test.vs` green, and `u1_facts_only_test.vs`'s first two tests.
5. **The session env and the hooks** (§2.3's env functions, §2.5).
   - Files: `analyzer.vs`, and `boot.vs`, a KERNEL PORT, not on the fast loop (`docs/procedure.md` §1 step 3).
   - PROBE PAIR. `bake-cut` assembles `boot.vs` from its `.vs`. `scripts/check-import-dag` must stay green: the new
     imports are driver → corpus.
6. **The records** (§2.6).
   - Files: `records.vs`, `session.vs`, `toolchain/records.vs` (the `types` verb).
   - FRONT SEED: both libraries are `front.sources` rows, so they reach `vs build` only with a new front seed and packs,
     which land with the pair (CLAUDE.md, "Main moves only with its packs and a current front seed").
   - `u1_record_line_test.vs` turns green here, without a pair: the test compiles `vs.toolchain.records` from source.
     NOT VERIFIED that the test runner compiles a toolchain library from source and does not take the front's copy.
7. **The probe pair**, with steps 1–6 frozen: `vs build --link <work>` (`docs/procedure.md` §1 step 7,
   [price:probe-pair]). On it:
   - run the u1 tests (`bin/vs test test/xfail/type-system/u1/<file>`, one at a time);
   - run the fast loop and a one-form harvest in both arms (§5);
   - run a two-request session, defining `f` in request 1 and `g` calling `f` in request 2. g's `F` row must name f's
     type, which checks that `ty-env` survives `ses_toss`;
   - run the byte-identity check of §5 over a mint of the corpus files in both arms.
   A red here is fixed at its producer and is a new unit for the next build (rule 22).
8. **The landing.**
   - The universe re-mint with the landed pair: every record gains its `type` line, every digest moves, and the stamps
     are re-written.
   - `records check` reads `stale 0 · doubled 0`.
   - The `types` verb reads `missing 0` over the corpus, which turns `u1_corpus_census_test.vs` green.
   - The byte-identity check (§5) passes.
   - The u1 tests move to `test/vs/` in the landing commit (`test/xfail/type-system/README.md`).

## 4. The tests (`test/xfail/type-system/u1/`)

| file | gaps | what each deftest asserts | green at |
| --- | --- | --- | --- |
| `u1_pass_trace_test.vs` | TS-U1.1 | `the-unshared-cell-fires` (q-vol's shape, `escape_analysis_test.vs`, records an `esc` firing); `a-plain-defn-fires-nothing`; `disarmed-records-nothing`; `the-trace-changes-no-answer` (the same node shape armed and disarmed) | 1, 7 |
| `u1_type_table_test.vs` | TS-U1.2 TS-U1.3 | canonical text (sorted unions and keys, flattening, renaming, strings); garbage reads nil and never throws; round trip; the rung's codes kept and the new ids clear of 0xF0–0xF4; in-flight valtypes (scalars, nil-or, a shared union slot, tuple, named, a run, any); flat layouts and the nil-or tag; joins (equal, long ⊔ double, nil ⊔ T, :none, collections covariant, tuple lengths, the union cap, Any absorbs) | 2, 7 |
| `u1_infer_test.vs` | TS-U1.4–TS-U1.8 | inferred types, in the one number model (Clojure's): arithmetic (literal, mixed, a `Num`-class scheme and its two instantiations, a wide literal times 2 is `:long`); value-dependent `/` (`[:or :long :ratio]` from longs, `:double` from a double) and `max` (`[:or :double :long]`); collections (a tuple literal, `conj` widening to a vector, `count` as a `Counted` scheme and at a tuple); rows (`:Get` on a parameter, at a map that has the key, at one that lacks it → `:nil`, `assoc` adding a double field, `dissoc`); nil narrowing (`if-let` over `get`, `when-let` of an absent key → `:nil`, `nil?` with the three ground calls); multi-arity (the 1-arity instantiating the 2-arity, both answers precise); variadic (`[[t0 & t1] :long]` and its call); recursion (a mutual SCC `od?` / `ev?` across a `declare`, and self-recursive `fact`) | 4, 7 |
| `u1_any_reasons_test.vs` | TS-U1.9 | `eval` → `:eval`; `apply` over a parameter → `:apply-unknown`, while `apply +` over a literal vector stays `:long`; `with-redefs` → `[:with-redefs "t/base"]`; a declared, never-defined callee → `[:no-summary "t/later"]`; `+` of a string → `[:no-instance :Num ":string"]`; a protocol method → `[:open-protocol "t/Shape"]`; a multimethod; a `^:dynamic` read; a macro; every fixture definition got a summary (inference never refuses) | 4, 7 |
| `u1_record_line_test.vs` | TS-U1.10 | `type-line`'s exact text; `read-record` answers `:type`, nil without the line, and the other keys unchanged; the type line is inside `record-digest`, and `minter` / `layout` stay outside it; an `F` row line splits into name and text; an unknown version reads as no type | 6 |
| `u1_corpus_census_test.vs` | TS-U1.11 | every record whose source is one of the thirteen corpus files has exactly one `type 1` line; every line is canonical (`ty-canon` is the identity); no written line holds a `[:Call` predicate; every Any reason head is from §2.1's closed list; no closure, rest-arm or kernel-port record has a type line | 8 |
| `u1_facts_only_test.vs` | TS-U1.12 | inference reads and never writes (`ty-anode-shape` of each analyzed root is equal before and after `ty-infer-root!`); `ty-arm!` off → `ty-infer-root!` answers 0 and stores nothing; the same source inferred twice gives byte-equal texts; independent definitions in another order give the same texts (determinism). The pair-level byte identity is §5's command, not a VS test | 4, 5, 7 |

Negative cases pinned:
- a type text outside the grammar is refused as nil, not guessed;
- a key a map lacks reads `:nil`, not the field type;
- unknown, dynamic and redefined callees stay Any;
- disarmed inference records nothing;
- no type line on a record that is not a definition.

## 5. The measurements

The row moves no scoreboard number by design (PLAN §8 row 1: "none, by design: correctness only"). What it must
measure:

| measurement | baseline (cited) | command |
| --- | --- | --- |
| compile-time cost per edit | `t-edit` 0.556 s (`toolchain/prices.tsv:34`, the fast loop's receipt) | `toolchain/fast-loop <probe dev image> <work>`, once with `VS_TYPES=0` and once without: its `FAST-LOOP: … T-edit max <ms>` line, both arms. Unit 1's cost is the difference, and it is reported against the 0.556 s row and the < 1 s bar the row's note cites |
| the stage-2 share | unmeasured: phase 0 receipt | the `T` rows of the two arms' sessions: the sum of field 3 (analyze µs), which includes `ty-infer-root!` (§2.5 item 3) |
| harvest of one form | `harvest-form` 22.3 s (`prices.tsv:25`) | `vs build` with one `core.vs` form edited, both arms: the `HARVEST:` line's wall time and `ty-close!`'s share (the `D` row of the dump) |
| session pages at `dump` | the eve family mint reached 31,921 of 32,768 pages (boot.vs:16967–16970, MEASURED 2026-12-10 there) | the `D` row's pages field of `vs build eve-mint …` (`docs/procedure.md` §1 step 5), both arms. A mint that traps is a red for step 7, not a footnote |
| bundle bytes | unmeasured: phase 0 receipt | the `RECORDS-BUNDLE:` line, both arms |
| the first `vs -e` | ≤ 50 ms, no build (CLAUDE.md, "A fresh install's first `vs -e`") | the CLAUDE.md measure on a fresh clone with an empty cache. Inference is disarmed outside THE SESSION (§2.3 `ty-arm!`), so this must not move |
| coverage | 7,652 corpus definition records (MEASURED this session, §1); typed / Any split unmeasured: phase 0 receipt | the records tool's `types` verb over `records`: the `RECORDS-TYPES:` line and its `-WHY` lines. The reason counts are the work list PLAN §4 names ("the reason list is the work list"). |
| byte identity (the done bar) | — | mint the corpus files twice with the probe pair, into two copies, `VS_TYPES=0` and default: `vs build mint <vs-tree> <cwd> <work-a> <out-a> --builder <probe.wasm> universe`, and the same into `<out-b>`. Then (1) every record's text with its `type` lines removed is equal in the two trees; (2) every `*.wasm` module file is equal (`cmp`); (3) the pair linked from each tree is equal (`cmp`). NOT VERIFIED: that `VS_TYPES` reaches the session under `vs-aot --host --inherit-env` (session-start.vs's docstring says the environment is passed through), and the `vs build` option that links from a records root other than the checkout's |

Why (3) is worth running when (2) holds: inference allocates in the slab during a compile. If any emitter decision
depended on an address (an identity-hash order, an intern id), the code would move. `ty-` code interns nothing; it
compares `.-name` strings and never calls `__vs-internId`.

## 6. Dependencies on other units

- **Unit 0 → unit 1:** the bare-leaf census (`census-bare-leaves-top400.txt`) seeds the prelude, and the pass-trace item
  (README §2).
- **Unit 1 → unit 2.** Unit 2's assumed names (`U2-unboxing.md` §2.1) map to these, and unit 1's names win:

  | unit 2's name | unit 1's |
  | --- | --- |
  | `tt/id` | `ty-id`, which takes text: `(ty-id ":long")` |
  | `tt/long?` `tt/double?` `tt/scalar?` | `ty-long?` `ty-double?` `ty-scalar?` |
  | `tt/in-flight` | `ty-in-flight` (bytes, as unit 2 assumed) |
  | `tt/unbox` | `(ty-entry-get t "unbox")` |
  | `tt/join` | `ty-join` |
  | `tt/summary` | `ty-summary`, which answers the scheme text, not `{:params :result}`: unit 2 reads the arity it needs from the text with `ty-read` |
  | `tt/slot-type` | `ty-slot-types name arity`, keyed by name and arity, not by IRFn: unit 2 maps its IRFn |

  - `tt/struct-impl` is not provided. Unit 2 adds it over unit 1's struct row: its commit (ts/unit-2
    `f26e39e19b`, posted in the mailbox in/u2.md 2026-12-11 10:55 PM ET) adds the field `impls` to row
    0x108 — the text of an EDN vector of `[proto method arity]` triples in source order (proto as
    written, `"P"` or `"ns/P"`; method its name; arity its param vector's count, `this` included);
    `"[]"` for none, nil for an unknown name. It is noted by `vs-deftype` in `ty-struct-impls`; the
    newest definition wins. Unit 1's `ty-entry-get` answers the field once the row carries it, with no
    change on this side.
  - The namespace is `vs.analyzer`, not `vs.type-table` (§7 Q1).
  - The table lives in a corpus file, as unit 2 requires. The callee stamp unit 2 asks for already exists (§2.6).
- **Unit 1 → unit 3:**
  - the per-definition entry, which unit 3 extends with effect and ownership facts on its own record lines;
  - the SCC schedule of `ty-close!`;
  - the constraint walk's op table, so unit 3 can add effect generation to the same judgment.
- **Unit 1 → unit 4:** `(ty-summary name)` for the summary table, and the per-SCC schedule. Unit 4's functions go in
  `analyzer.vs` with a `caps-` prefix (`U4-capabilities.md` §2.1, its own stated fallback). Its record lines follow
  unit 1's.
- **Unit 1 → unit 5:**
  - a type per analyzed node position, through `ty-slot-types` and the solved frame of the last root;
  - the collection constructors it reads (`:range`, `:lazy`, `:sorted-map`, `:vec`, `:map`, `:set`, `:string`);
  - the class membership `:Counted` / `:Reducible`.
  - Unit 5 asked for `(ty-of form env)` at a reader-form walk position (`U5-fused-pipelines.md` §2.1). Unit 1 types
    analyzed nodes, not forms (§7 Q4).
- **Unit 1 → unit 6:** `ty-rules`, the rules as data (premises, conclusion, id), and §2.1's vocabulary
  (`U6-vsm-model.md` row 1 of its dependency table). The ground-call `:none` rule and the ambiguity rule are named
  obligations. The `:Arith` rules are Clojure's model only (§2.9), which is the one model unit 6 writes (PLAN §9 point 8).
- **Unit 1 → unit 7:** each binding's table entry (`ty-entry-get … "in-flight"`). No typed core is recorded, and unit
  7's step 5 adds its CIR emission itself, as its spec already allows.
- **Unit 1 → unit 8:** the pass-firing trace is the before / after instrument for each retirement.

## 7. Open questions, each with a recommendation

1. **A new corpus file, or a section of `analyzer.vs`?** A new corpus file means editing every list of the thirteen
   files:
   - `src/vs/toolchain/records.vs:1103`, `manifest.vs`, `corpus.vs`, `bake.vs`;
   - `toolchain/vs-build.vs`, `byform-land`, `chain`, `caps-ctor-src-files.txt`;
   - `scripts/check-artifact-freshness`;
   - `docs/build.md:171`, and CLAUDE.md's "The thirteen corpus files".

   Those files were found by grepping for `compiler_utils.vs`. **Recommend `analyzer.vs` for unit 1.** It is a corpus
   file, so unit 2's requirement holds, and the plan places L1 "in the analyzer". A split into `src/vs/types/` is one
   landing later, if unit 4 wants `vs.types.caps`, made in a commit that names its consumers.
2. **Inference outside THE SESSION?** **Recommend disarmed** for unit 1. Nothing reads the facts, and PLAN §7 says
   nothing is added to the launch path. Unit 2 arms it where its emitter needs types, and re-measures the `vs -e` gate
   then.
3. **Rémy rows or lookup predicates?** In Clojure, `(:x p)` of a map without `:x` is nil. A Rémy "has field x" claim
   would type a call with a map that lacks `:x` as a mismatch, when the answer is a plain nil. **Recommend the
   predicates** (§2.1): they give the nil the runtime gives. Literal maps still are closed rows, and `assoc` / `dissoc`
   still extend and remove fields, which is the idiom PLAN §4 names.
4. **Unit 5's `ty-of form env`.** **Recommend** that unit 5 plans over analyzed nodes, or over the forms with a
   form → node map that unit 5 builds. Unit 1 has no type for a reader form before its expansion, and inventing one
   would be a second inference.
5. **The ground-call `:none` default.** **Recommend keeping it**, with unit 6 proving it. Without it every
   nil-narrowing call site that passes `nil` reads `[:any :ambiguous]`. If unit 6 cannot prove it, replace it with
   `:ambiguous`; the change is one rule.
6. **`^:static` namespaces** (PLAN §9 item 3). **Recommend not in unit 1.** Turning Any into an error reads the facts.
   The first unit that reads them (unit 2) can add it, behind its own test.
7. **Eve and other non-corpus records** get type lines when re-minted with the landed pair (the same session path). The
   done bar counts corpus records only. **Recommend** reporting their coverage on the `types` line without gating on it.
8. ~~Do `[:lang-model …]` sites count against the done bar?~~ ANSWERED (John, 2026-12-11; §2.9): there is no such
   reason. The marker is removed by unit N, and the corpus is typed after it.

## 8. Discrepancies found while reading (for the coordinator)

- PLAN §1 says `src/vs/analyzer.vs` is 23,597 lines. At the plan's own commit `0b3ad8fd4e0` it is 23,850
  (`git show 0b3ad8fd4e0:src/vs/analyzer.vs | wc -l`).
- PLAN §1 says `records/` holds 19,247 record files. `git ls-tree -r --name-only 0b3ad8fd4e0 records | grep -c
  '/record$'` counts 19,432. Phase 0's README also says 19,432.
- The brief's cited lines have drifted: `primitive RETURN hints` is at 2492, not ~2444; `primitive PARAMETER hints` at
  2536, not ~2488; `tag-sym-resolves?` at 2194, not ~2146; `type-def-find` at 19714, not ~19510.
- `type-def-find` is the WIT interface's lookup. It is not a value-type facility.
- `purity-infer` is defined in `analyzer.vs` (8837). PLAN §1's table places it in `macros.vs`, which only names it
  (macros.vs:86).

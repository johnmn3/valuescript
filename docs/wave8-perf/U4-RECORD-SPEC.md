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

## 6. John's door rule (2026-12-01) and what that day measured

The rule, verbatim: "Anywhere inside an atomic transaction, we treat things as persistent. On the edges, at disk and io
boundaries, we convert to flat. It's basically between atoms and io boundaries that we need this third representation
to be active. disk<->atom, disk<->socket, socket<-> atom, disk<->disk, atom<->atom, etc." · "we need flat to answer for
the handlers for all io/disk/etc. Between IO and atoms, it's pure view types that never allocate or reclaim anything."
· "Between io and atoms, we'll do the same check to see if we're in a transaction and, if not, we always use the view
type." It is `docs/contention-domains.md`'s frame (the doors are deref and swap; his ruling of 2026-11-21 there).

So the kind of a value is decided by WHERE it is, at the doors — not by how a call site is spelled (§3 and §4 above key
on spelling; this tree deleted a spelling recogniser once already, analyzer.vs DEFER's header, 2026-11-24).

**In eve (the reference implementation of the rule; local branch perfc/view-type over eve 6f52953, staged as patches
at `perfc/view-spike` bench/perfc/view-type/eve-staged/, receipts beside them).** eve-deftype generates a third kind,
`Type__View`. The constructor's existing check (`*domain-sio*`) answers it outside a swap; the store builds the
persistent kind from a view (root and nested); a read out of an atom answers the view, one field read in place and kept;
the packer writes a view as its type's flat form. Proven by a portable test on nine hosts (JVM, babashka, jolt,
ClojureScript, nbb, Glojure, Basilisp, jank, ClojureCLR). Construction outside a swap and reference-field reads are one
to two orders of magnitude faster on every host timed; cached-field reads are unchanged.

**On VS, what is built.** §3's in-flight form as an analyzer pass (analyzer.vs `rv-form`, pair d48f0cabdb9e5bf0): a
value built in the function is its fields held in locals. Three processes a side: `(:a r)` summed 992-1,023 -> 1.0-2.3
ns; `(:b (R. i 2))` 12,695-13,307 ns and 21 allocations -> 1.1-1.9 and none. It is a correct special case of the rule
(a value that reaches no door is never built) reached by spelling, not the rule.

**On VS, what is not built: the rule itself.** VS has no run-time notion of "inside a swap" for a constructor to check
(no such word in program_runtime.vs, core.vs or thread_word.vs, MEASURED 2026-12-01), and a record outside an atom is
still the persistent map. The VS form of the rule is §4's flat row made the record's kind between doors: a constructor
outside a swap answers the fixed-layout struct block deftype already has (kind 2), every field read is `rt-field`'s
load, and the persistent map is built only at a store or where a map operation needs one (§4, "Extra keys").
What it needs, in order: (1) the swap's entry and exit marking the thread (a thread word; rule 12's conditions);
(2) the constructor's branch on it; (3) the store door building the persistent record from a struct; (4) the map
operations' fallback. None of it is started.

**Measurements that size it** (shipped pair fa6ad04c, one thread, `(if (nil? (:f x)) …)` so no boxed sum unless said):
the keyword read of a record that arrives as an argument 453 ns (a call of `vs.core/prog--get--2`); a struct deftype's
ref field read in place 39 ns; `(.-b (T. i 2))` 2,551-2,682 ns where `(:b (R. i 2))` is 12,695-13,307; a boxed sum's
add past 65,536 about 600 ns (M4) whatever the read costs. The in-place read over the PERSISTENT layout (pairs
aa0b57c8 / bff825e5 / 8827be03, `perfc/view-rest`) is parked: it was never emitted, because THE INLINER replaces a
small core defn by its body before the emitter runs; the kernel row as its miss path costs 3,382 ns against the keyword
read's 453. Its receipt has the facts (bench/perfc/runs-2026-12-01/view-rest-aa0b57c8698c4be7.txt on that branch).

## 7. The view through a let and across a call (2026-12-01; built and measured, branch `perfc/view-door-land`)

§6's in-flight unit serves a value built and read in ONE function. The hand gates of 1:45-2:00 PM ET
(`bench/perfc/runs-2026-12-01/door-gates.txt`, pair d48f0cabdb9e5bf0, one thread) measured what happens one step
further, where a value is made in one stage and read in the next:

| shape | ns an element | allocations |
| --- | --- | --- |
| `(:a (R. i 2))`, the constructor in the frame (the bar) | 1.2 | 0 |
| `(:a (mk i))`, `mk` a small defn of `(R. i 2)` | 13,011 | 21.0 |
| `(transduce (comp (map mk) (map :a)) + 0 (range n))` | 15,178 | 21.0 |
| `(transduce (comp (map inc) (map inc)) + 0 (range n))` (the bar) | 4.3 | 0 |
| `(let [r {:a i :b 2}] (+ acc (get r :a)))` | 8,543 | 15.9 |
| the same read spelled `clojure.core/get` | 1.5 | 0 |

Three causes, each read from the tree and each confirmed by a row:

1. **The analyzer's own drop defeats the in-frame view.** `lu-let-form` (A1, THE DROP) writes
   `(vs.core/rt-drop-own r)` for exactly the let bindings whose every use is a read; `dvw_esc` counts that call as an
   escape, so every such binding is built. The last two rows are the proof: a read the last-use pass does not count
   (a qualified `clojure.core/get`) gets no drop and is served. Measured on the shipped pair too. Every stage of a
   fused loop is such a let (`macros.vs -f1-body` binds each map step's result).
2. **The view does not look through a record's constructor.** Once THE INLINER has copied `R--vs-new`, the value is
   `(vs.core/rt-typed-t <map literal> 1 w)`; two small defns of a plain map literal ARE read through (1.9 ns, 0).
3. **A fn-literal stage is a let that renames the value.** F1 beta-reduces `(fn [r] (:a r))` to
   `(let [r y] (:a r))`; the bare `y` in the init is an escape. `{:keys […]}` destructuring is the same shape with one
   more step: `(if (seq? m) (seq-to-map-for-destructuring m) m)`.

The unit (`program_runtime.vs` `dvw_*`, one kernel-port change, no corpus change): THE DROP (a value never built has
nothing to drop: the call answers nil), THE RECORD (`dvw_rec`: a kind-1 construction over a served map literal is
read as that literal; `count` leaves the `:vs-type` entry out), THE RENAME (`dvw_alias` / `dvw_escl` / `dvw_repl`:
the local itself or the destructuring `if`, in a nested let and in the binding let), THE WRAPPED ARGUMENT
(`dvw_inner`: `(read (let [p a] AGG) k)` is `(let [p a] (read AGG k))`). `test/vs/view_door_test.vs`: 54 assertions;
on the pair before the change 45 pass and the 9 that fail are its nine allocation pins (15,913 … 20,662 allocations
per 1,000), so every answer is already right and only the building changes.

What it still does not reach, and why (the run-time side of the door rule, §6's four steps, unchanged): a producer
THE INLINER does not take (past its node budget, or holding a loop, a `try`, interop), a consumer inside a nested fn
(the inliner works in a def root), a callee called by value. There the value crosses a real call and is built.

**What the builds measured (2026-12-01 evening).** Four pairs, each a step:

| pair | adds | `view_door_test.vs` |
| --- | --- | --- |
| d48f0cab | (before) | 45 / 54 — the nine allocation pins fail |
| 0b715d18 | THE DROP, THE RECORD, THE RENAME, THE WRAPPED ARGUMENT | 51 / 54 |
| a7c7dce7 | THE KEYWORD STAGE (`macros.vs` auto-walk-fold: a keyword stage written in place, not bound to a temp) | 52 / 54 |
| ee866d20 | THE RET (`dvw_ret`) and THE ONE-FORM DO (`analyzer.vs` vs-do) | 54 / 54 |

Two more causes, found on the way, each read from a probe:

4. **A keyword stage is a call of an unknown local.** auto-walk-fold bound every stage fn that is neither a symbol nor
   a beta-reducible fn literal to a temp, so `(map :a)` became `(g__k_j y)`, which the view counts as an escape:
   `(transduce (comp (map mk) (map :a)) + 0 (range n))` 20,660 allocations for 1,000 elements, 22 after.
5. **A one-form `do` costs a loop's unboxed carry.** `(recur (inc i) (do (+ acc (+ i 2))))` 213 allocations for 300
   passes and 702 for 1,000, the same loop without the `do` 2 and 2; the analyzer's last-use wrapper puts a let's value
   in one, so every served let-bound literal paid it. `vs-do` answers `(do x)` as `x`. THE RET collapses the wrapper
   itself, `(let* [g v] nil … g)` once its drops are nil.

A method note: the same defn measured in different program files gave different allocation counts (2 / 642 in one,
213 / 702 in another), so the per-file gates of that afternoon were confounded; the table that decided (each case its
own program, two processes) is `bench/perfc/runs-2026-12-01/view-door-iso.txt`. Receipts: `view-door-0b715d18.txt`,
`one-form-do-ee866d20.txt`, `one-form-do-regression.txt` (51 files, nothing fails only on the new pair). The
step-less reduce (`(reduce (fn …) init src)` with no stage) was built beside these and did not take effect — its site
is emitted and its arms reachable, its pins stay at the unfused counts — so it is not on the landing branch
(`stepless-a7c7dce7.txt` names what is known).


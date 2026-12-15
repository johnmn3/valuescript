# Unit 3 — effects and ownership

Written 2026-12-11, 10–11 AM ET, from valuescript main `73cc31ba0f2` (branch `claude/brave-babbage-fnyrq0`). Every
file:line below was read at that commit. The shipped pair's manifest names source `eab63e12d4e`
(`src/vs/kernel/wasm/valuescript.manifest.json`, `sourceCommit`); `git merge-base --is-ancestor 869cd8364c7
eab63e12d4e` succeeds, so ESC's remediation G1–G3 is in the shipped pair (VERIFIED). Unit 1's spec
(`docs/type-system/U1-types-as-facts.md`) was not present when this was written; §6 names exactly what this unit
needs from it.

## 0. The unit

Every definition gets two facts beside its type: an **effect row** (what evaluating or calling it can do: allocate,
read or write a cell, throw, do I/O, start a thread, and in unit 4 each capability) and an **ownership summary** (for
each parameter, whether the callee only borrows it, consumes it into its result, or lets it escape; for the result,
whether it is fresh, an update of a parameter, a part of one, a scalar, or shared). Both are inferred per definition,
bottom-up over the call graph, stored in the definition's record, and read by callers instead of inlining them. The
effect row replaces `purity-infer` and is what F1 and unit 5 read for fusion legality. Ownership is a static account
of THE TALLY's holds and drops (Perceus / FBIP, PLAN §9 point 1): ESC's LOCAL / READ-SINK / SHARED become ownership
classes, ZH's linearity becomes "an owned value consumed once", L21's last-use reads become "passed to a borrowed
parameter". The shape passes stay and become clients (they consult the summaries where they used to stop); unit 8
retires them. The new rewrite the unit adds is the interprocedural one the archaeology names as never built (row 14):
a map of cells that only its own frame and borrowing callees touch is threaded through those callees as one owned
state vector, so its cells are locals and its collections are owned accumulators.

The plan's row, verbatim (`docs/type-system/PLAN.md` §8):

> | 3 | **Effects and ownership.** The effect rows replace `purity-infer`. Ownership replaces ESC's classes, ZH's linearity and L21's last uses, interprocedurally, from summaries | modi's map of volatiles and the cell-holding-a-collection case fire (the archaeology's two misses) | q-vol 9.94 → 1.84 s, cell map 17.48 → 0.81 s (archaeology, probe-pair hand results); `v1` / `mb7` modi rows, which did not move |

**What "fire" means on this tree.** Both misses, in their frame-local form, have been closed by the shape passes since
the archaeology was written: `esc-zh-loop` (`src/vs/analyzer.vs:6618-6645`, "THE CELL'S COLLECTION IS ZH'S") hands
ESC's carried loop to ZH, and `test/vs/escape_analysis_test.vs` pins `q-vdot`, `q-mb7` and `q-mb7-direct` under 20,000
allocations for 10,000 conj (`a-collection-cell-is-a-transient`, `a-let-exit-is-local`). What still misses is modi as
it is written (`src/engine/emit-c/modc-vs/modi.vs`, namespace `modvs.modi`): its per-function state is built by a
constructor call, `F (assoc (new-fn M idx ty locs) :writes …)` (modi.vs:939, `new-fn` at :472), not a map literal in the
let (THE CELL MAP requires a map literal, `(if (form-map? v)` at analyzer.vs:6583). It is threaded through the 34
helpers whose parameter vector starts `[F` (grep of modi.vs) and a `step` of 194 lines (modi.vs:731-924), which THE
SEEN CALLEE cannot inline (depth < 4 at analyzer.vs:6520; no recur in the callee's body, :6464). So the done bar here is: **the modi shape — state from a constructor, threaded through helpers and a large
step fn — classes LOCAL and its cells and their collections leave the heap**, with the frame-local cases kept.

## 1. What exists today

**The two purity inferences.**

- `vs.macros/purity-infer` (`src/vs/macros.vs:8837`, its dispatch `purity-infer2` :8780, `purity-join` :5382, rosters
  `-pure-builtin?` :5125 and `-impure-builtin?` :5338, public `inferPurity` :8849). Answers "pure" / "impure" /
  "unknown" from head names; a local call head is "pure" (`purity-sym` :8698, locals first). VERIFIED by grep: nothing
  in `src/` calls `purity-infer` or `inferPurity` except its own recursion (the archaeology's row 13 says "used by the
  fold/par gates"; on this tree it is not — the gates use F1). Its roster is still read, through `purity-sym`, by
  F1's `f1-core-verdict` (analyzer.vs:7096).
- F1's gate (`src/vs/analyzer.vs` 6975-7560): `f1-purity` :7346 (a form in value position), `f1-arg-purity` :7376 (a fn
  where it is called), `f1-call-purity` :7315, `f1-qverdict` :7127, `f1-core-verdict` :7096 (macros' roster plus
  `f1-core-extra-pure?`), the per-unit table `f1-verdicts` :7000 filled by `f1-note-def!` :7514 and `f1-verdict!`
  :7113. A local call head is "unknown"; a self call reads no verdict yet; a `:dynamic` / `:redef` name or a
  with-redefs'd one (`f1-meta-rebind?` :7394, `mark-redef-vars!` :4885) is "unknown". The table lives in an atom for
  one compile; nothing crosses records.

**ESC and THE UNSHARED CELL** (analyzer.vs 5897-6830). `ua-let-form` :6668 is tried by `vs-analyze-list` :6798 at
:6824 (before THE VIEW, IN FLIGHT `rv-form` :3826 and THE COUNTED RANGE). The header :6378-6398 states the three
classes: (a) LOCAL, (b) READ-SINK, (c) SHARED. THE CELL MAP `esc-sra-let` :6568, THE SEEN CALLEE `esc-inline-call`
:6444 / `esc-inline` :6505 (unit defns of this namespace from `agg-defs` :8920 via `f6-direct-def-ent` :9733, depth
< 4, no recur, hygienic), THE CARRIED LOOP `ua-carry-loop` :6358, `esc-zh-loop` :6630, THE TRY in `ua-exit`, the
read-through heads :5966. User namespaces only (`java-lowering?` :20142). `VS_ESC_TRACE=1` traces refusals
(`esc-trace!` :5926).

**ZH** (analyzer.vs 12318-14065). Header :12318-12339; `zh-init-ok?` :12341 (seed: an empty literal, or a local
bound outside the loop — P9); `zh-on?` :12351 (`VS_ZH=0` off); `zh-capture-head?` :12385; `zh-read-ok?` :12404 (a
read is the first argument of core `get` / `count` / `nth`); `zh-lin` :12655; THE OWNED LOOP ACCUMULATOR :12737,
`zh-loop-site` :12830, `zh-site` :12884; THE LAZY SPINE :12907; `zh-var-check` :12446 and `zh-guard` :12451 (the
with-redefs guard: a site runs as written when a guarded var no longer holds the fn it was made from); `zh-walk-top`
:14060; `zh-splice` :14065; named steps copied once per root form as `NAME__zh`.

**L21 / EM7 last-use frees** (analyzer.vs 23185-23850). Header :23185-23220 (A1 drop, A2 supersession, A3 fresh bit,
C2–C4). `lu-fresh` :23224 with `lu-fresh-name?` :23226 and `lu-add-fresh!` :23239; `lu-noret` :23390, `lu-noret?`
:23397, `lu-arity-notes!`, `lu-note-noret!` :23451, `lu-note-def!` :23474 (called at :1917 for every def); the use
classifier `lu-use` :23564 and `lu-use-call` :23542, which reads a callee's notes **only for a corpus callee (`vs.*`)**:
"a session is a REPL, and a caller framed under a user callee's summary would run against a later redefinition"
(:23548-23551). Hooks: `lu-let-form` :1302, `lu-loop-form` :1348.

**Where the passes run.** `auto-walk-eligible?` :16245 (root scope, program namespaces only — not `vs.*`, :16249) notes
every root def (`f1-note-def!`, `agg-note-def!`, …, :16258); `auto-walk-analyze` :16324 runs KSR, F5, ZH
(`zh-walk-top`), F1, then splices ZH's helper defs (`zh-splice`) in front of the root form. ESC and L21 run later,
inside `vs-analyze-list` and the let / loop analysis. ESC's own note (:6618-6622, and the G3 hoist note :12481-12484)
records that a def cannot be added from inside ESC because the root's splice has already run.

**Records** (`src/vs/toolchain/records.vs`). `record-text` :1886 writes `vs-record 1`, name, source, span, order,
module lines, leaf lines, `inline` lines (from the session dump's J rows, parsed at :1569 inside `units-of` :1557;
written by `boot.vs` `ses_unit`, boot.vs:230 and :15422), then `layout`; `with-minter` adds `minter`. `record-digest`
:216 leaves out only the provenance lines `layout ` `minter ` `order ` (:197): any other line is in the digest a
dependent's `built/` stamp names, so a changed summary line re-stamps and recompiles every caller built against it
(`docs/procedure.md` §1 step 5, the provenance rule).

**The memory model it describes.** THE TALLY (`docs/memory-model.md` §THE TALLY): the writer holds what it stores and
drops what it lets go; a count reaching zero queues the block under the epoch; a lost CAS frees its own log; a frame's
own last-use frees skip a block a holder counts. "What the model does not contain" (memory-model.md :124-143): no
reachability scan, no collector, no arena or scratch beyond rule 12's four clauses. Ownership here adds no mechanism:
it decides, at compile time, which of the existing operations (an in-place transient write, `rt-drop-own`,
`rt-supersede`, no cell at all) a site may use. Volatiles are ephemeral atoms and `vswap!` is a swap
(`docs/semantics.md` §Volatiles, :304-317); a plain-write `vswap!` was dropped by ruling (archaeology row 9) — this unit
does not reopen it: the sound form is no cell at all.

**The capability registry** (`src/vs/cap.vs:14`, `vs.cap/capabilities`, 35 names: `"wasi:…"`, `"vsx:eval"`,
`"vsx:threads"`, `"vsx:host"`). Unit 4 turns each into an effect label; this unit reserves the place.

**Pins that must stay green** (they pin the shape passes this unit leaves as clients): `test/vs/escape_analysis_test.vs`,
`test/vs/unshared_atom_test.vs`, `test/vs/zh_local_seed_test.vs`, `test/vs/zh_with_redefs_test.vs`,
`test/vs/zh_bare_source_test.vs`, `test/vs/transient_owner_test.vs`, `test/vs/transients_test.vs`,
`test/vs/lu_noret_test.vs`, `test/vs/fold_fusion_test.vs`, `test/vs/canonical_form_test.vs`; and
`test/xfail/vs-temporaries/lu_frees_test.vs` (red on the committed builder by its own docstring).

## 2. Interfaces

Owner of everything here: unit 3, in a new section of `src/vs/analyzer.vs`, **"EFFECTS AND OWNERSHIP (U3)"**, placed
after F1's gate (it reads `f1-qname` :7056, `f1-core-head?`, `f1-local?`, `f1-meta-rebind?`) and before ESC
(analyzer.vs:5897 is earlier in the file; the section is reached through `declare`, as ESC already declares ZH's
names at :6398). Internal names are prefixed `eo-`. Three public names are the ones unit 5 already wrote against
(`U5-fused-pipelines.md` §2.1): `row-of`, `own-of`, `param-use`. Open question 1 is whether this belongs in unit 1's
file instead.

### 2.1 The effect row

```clojure
{:labels #{:alloc :read-cell :write-cell :throw :io :spawn :any}   ; any subset; #{} is pure
 :cells  #{[:r [:p 0 :code]] [:w [:g "my.ns/counter"]]}            ; cell effects that leave the frame
 :latent #{0}}                                                     ; params this fn CALLS (their rows join at a call)
```

- Labels: `:alloc` (builds a block), `:read-cell` / `:write-cell` (deref / swap!, reset!, vswap!, vreset!,
  compare-and-set!, a `^:mutable` field's `set!`), `:throw` (an explicit `throw`, or `ex-info` thrown), `:io` (a
  host-bound Var, the `-impure-builtin?` I/O names, `rand*`, clocks), `:spawn` (`future`, `pmap`, `send`, `agent`
  work, `thread`), `:any` (an unknown callee was reached: a local call head, a forward reference, a `:dynamic` /
  `:redef` / with-redefs'd var, interop, `apply` over an unknown fn, `eval`). **Unit 4** adds one label per name of
  `vs.cap/capabilities` (strings, e.g. `"wasi:cli/stdout"`) and refines `:io` into them; nothing here reads `:io`
  except the purity projection, so the refinement changes no answer of this unit.
- Partiality of a builtin (`nth` out of range, integer `/` by zero) is not `:throw`: both existing inferences call
  those pure, and unit 5's rule 3 (`U5-fused-pipelines.md` §2.5) is written for explicit throws.
- Cell targets: `[:p i k…]` the cell reached from parameter i through keyword keys k…; `[:g "ns/var"]` a cell held by
  a var; `[:free "name"]` a free symbol (only from `eo-effect-of-form`). A cell created in the frame whose binding
  class is `:local` (§2.3) contributes **no** cell effect and no `:read-cell` / `:write-cell` label: its effects are
  masked (PLAN §6: "The unshared atom is a cell whose effect row stays in its frame").
- Calling a fn value: a call of parameter i adds i to `:latent`; at a call site `(h a0 … an)` the callee's `:latent`
  indices are instantiated with the arguments' latent rows (a fn literal's body row, a var's summary row, `:any` for
  anything else). `(mapv inc xs)` is `#{:alloc}`; `(mapv f xs)` with f a parameter puts f's index in `:latent`.
- The row is of the source as written: an allocation a rewrite later removes still reads `:alloc` here (unit 7's
  claims are about the rewritten code). `:alloc` means the program builds a block: a collection, a closure, a cell, a
  string, a record, a lazy seq. A number's box is not counted: whether a number is boxed is unit 2's representation
  choice, and both existing inferences call arithmetic pure.
- A lazy result's deferred effects are charged where it is built: `(map println xs)` carries `:io` though nothing
  prints until it is realized. That is conservative, and it is `purity-infer`'s answer.
- **Which summaries a caller reads.** Only those of definitions that precede the caller in its file, or that live in
  a namespace its file requires (their records), or the corpus. A forward reference (`declare` then a later `defn`)
  is `:any`, whatever the session or the records tree happens to hold, so a record's summary never depends on build
  history (CLAUDE.md, "build-twice"; F1's same rule for a self call, analyzer.vs:7511-7513).

**Purity projection** (`eo-purity [effect] → "pure" | "impure" | "unknown"`): "impure" when the labels meet
`#{:write-cell :throw :io :spawn}` or any unit-4 capability label; else "unknown" when they hold `:any` or
`:read-cell`, or `:latent` is non-empty; else "pure". `^:pure` / `^:impure` marks (`readFusionFlags`, macros.vs:8838)
override as they do today. `eo-purity-of-form [form]` answers `inferPurity`'s convention: for a fn literal, the row of
calling it; for any other form, the row of evaluating it, free symbols unknown.

**Deliberate differences from `purity-infer`**, each pinned: a local call head is "unknown", not "pure" (F1's own note,
analyzer.vs:6979-6983); a frame-local cell's writes are masked, so `(let [v (volatile! 0)] (vswap! v inc) @v)` is
"pure" where `purity-infer` says "impure"; a call of a user defn with a summary is decided, where `purity-infer` says
"unknown". Against F1's verdicts the projection is meant to agree wherever F1 decides: F1 already answers "unknown" for a
local head and reads a user defn's verdict by name. The one place masking can differ is a step fn that creates and
writes its own cell, which F1 calls impure and the projection pure; whether any fused site's step does so is NOT
VERIFIED, and step 4 re-runs `fold_fusion_test.vs` and `canonical_form_test.vs` to pin it.

### 2.2 The ownership summary

```clojure
{:params [:borrowed :consumed :shared]   ; one per fixed param; a rest param is :shared
 :result :fresh}                         ; :fresh | [:reuse i] | [:alias i path] | :scalar | :shared
```

- `:borrowed` — the callee neither keeps the argument nor any block of it past the call, and does not return it whole:
  it reads it, derefs it, writes cells reached from it, passes it to borrowed parameters. A part may be returned
  (`[:alias i path]` with a non-empty path): the argument's own top block stays the caller's.
- `:consumed` — the argument, whole, may flow into the result (returned, stored in a value the callee returns, or
  updated by path copy or in place into the result) and nowhere else.
- `:shared` — it may reach anything else: a cell (an atom, a volatile, a var — a value written into a cell is
  shared even when the cell is reached from a borrowed parameter), a collection the callee does not return, a closure or lazy
  body (`zh-capture-head?`'s list, analyzer.vs:12385-12397, is the capture set), another thread, a thrown exception's
  data, an unknown callee, a rest param.
- Result: `:fresh` (a block no one else holds: a literal, a constructor, a fresh callee's result); `[:reuse i]`
  (param i updated — unique exactly when the argument was; FBIP: an owned argument may be updated in place);
  `[:alias i path]` (param i or a part of it, unchanged; path elements are keywords for `(:k x)` / `(get x :k)`, `"@"`
  for a cell's content, `"*"` for an element); `:scalar` (a number, boolean, nil, keyword, char — from unit 1's type,
  or a literal); `:shared` (anything else). Joining two paths' results: `[:alias i []]` and `[:reuse i]` join to
  `[:reuse i]` (unchanged is the trivial update); any other two different results join to `:shared`.
- A recursive group is solved by fixed point from the optimistic bottom (`:borrowed`, `:fresh`, empty row) upward;
  each lattice is finite (`:borrowed < :consumed < :shared`; result to `:shared`; labels a finite set over the
  definition's names), so the iteration ends.
- Unknown callee (§2.1 `:any`): every argument `:shared`, the call's result `:shared`.

### 2.3 Binding classes (ESC's classes, from ownership)

`eo-binding-classes [src qname] → {"name" class}` for every let / loop binding in the body of `qname` (the test
surface; the analyzer computes the same per let as it analyzes it). Classes:

- `:read-sink` — the value is fresh, and every use is a read or a borrowed argument (L21 A1's "every use is a READ",
  extended to user callees through their summaries). L21 drops it at its last use; THE IN-FRAME VIEW may never build
  it.
- `:local` — the value is fresh (a literal, `(atom x)` / `(volatile! x)`, a `:fresh` call, a map whose values are such),
  and every use is a read, a borrowed argument, a cell write's target, or a consumed position whose result rebinds the
  same name linearly (ZH's rule); it is never captured, stored, returned, sent to a thread, or passed to `:shared`.
- `:shared` — anything else (ESC's (c)).
- `:scalar` — an immediate (unit 1's type); no class applies.

`own-of [form env] → :owned | :borrowed | :shared` (unit 5's contract, `U5-fused-pipelines.md` §2.1): `:owned` when the
form is a fresh value or the last use of a `:local` / `:read-sink` binding; `:borrowed` when it reads a binding another
holder keeps; else `:shared`. `param-use [fn-form i] → :borrowed-read | :escapes`: `:borrowed-read` when the fn
literal's own summary has param i `:borrowed` and no cell effect through it. `row-of [form env] → labels`: the label
set of `form` (for a fn literal, of calling it), `:latent` folded to `:any`. `env` is `{:locals <F1's locals vector>
:ns <nsc> :classes <binding classes in scope>}` — F1's locals shape (`f1-locals0` :7007).

### 2.4 The query and plumbing functions (analyzer.vs, the U3 section)

| function | what | hooks into |
| --- | --- | --- |
| `eo-on?` | `VS_OWN=0` turns every U3 rewrite off (the passes run exactly as today); unset or other, on | read once, as `zh-on?` :12351 |
| `eo-trace!` | `VS_OWN_TRACE=1` prints each summary, class and refusal with its reason | as `esc-trace!` :5926 |
| `eo-note-def!` [form ns] | infers the def's summary (one per arity), stores it in this compile's table `eo-table` (an atom, newest last, the `f1-verdicts` idiom), and hands it to unit 1's record channel | called beside `lu-note-def!` at :1917, which every def reaches — corpus namespaces too, where `auto-walk-eligible?` (and so `f1-note-def!` at :16258) does not run |
| `eo-summary-of` [qname argc] | this compile's table; then the loaded-record summary (unit 1's reader); then the pair's corpus table (unit 1); else `nil` (= unknown) | — |
| `eo-infer-source` [src] | reads and analyzes a source string in a fresh compile and answers `{qname [summary …]}`, each summary `{:arity n :rest bool :effect … :own …}` | test surface; drives `vs.reader/read-string-all` and `vs-analyze` as `test/vs/source_loc_test.vs` does |
| `eo-summary` [sums qname] / `eo-summary-arity` [sums qname n] | the one fixed arity's summary / arity n's | test surface |
| `eo-effect-of-form` [form] | the row of evaluating one form in namespace `user`, free symbols unknown | test surface |
| `eo-purity`, `eo-purity-of-form` | §2.1 | F1: `f1-qverdict` :7127 answers `(eo-purity …)` of a user callee's summary when `f1-verdict-find` has none; `f1-core-verdict` :7096 answers the corpus summary's projection when there is one, the roster otherwise |
| `eo-lines` [summary] / `eo-parse-lines` [lines] | the record text of §2.5 and back | unit 1's channel |
| `eo-binding-classes`, `row-of`, `own-of`, `param-use` | §2.3 | ESC, ZH, L21, unit 5 |
| `eo-walk-top` [form ns] | the root-form rewrites of §3 step 8 (THE CONSTRUCTOR SEEN, THE STATE VECTOR) | `auto-walk-analyze` :16324: `ow (if (eo-on?) (eo-walk-top f5 ns) f5)` between F5 and ZH, its instance defs pushed onto `zh-helpers` so `zh-splice` puts them in front of the root form |

"The effect rows replace `purity-infer`" is done at its live consumer: F1's gate is the only reader of purity on this
tree (`purity-infer` / `inferPurity` have no caller in `src/` but their own recursion, VERIFIED by grep), so F1 reads
the projection and `vs.macros/purity-infer` is left as it is — the u3 test compares against it — until unit 8 deletes
it in a commit that says why. No call from macros.vs into the analyzer is added (macros.vs is compiled first).

### 2.5 The record lines

One `effect` and one `own` line per arity, after unit 1's summary line(s) and before `layout` (record-text,
records.vs:1886-1900). Both are inside the record digest (they are not provenance, records.vs:197): a summary that
changes re-stamps every dependent, which is what makes a caller built against a summary recompile when it changes.

```
effect <arity> <labels> [<cell> …] [latent=<i>,<j>…]
own <arity> <modes> -> <result>

arity   := <n> | <n>+          ; n fixed params, + a rest param
labels  := - | <label>(,<label>)*   ; canonical order: alloc read-cell write-cell throw io spawn any, then unit 4's names sorted by bytes
cell    := r:<target> | w:<target>  ; sorted by bytes
target  := p<i>(.<kw-name>)* | g:<ns>/<name>
modes   := - | <m>(,<m>)*      ; m: b (borrowed) c (consumed) s (shared)
result  := fresh | scalar | shared | reuse:<i> | alias:<i>(.<step>)*   ; step: a keyword name, @, *
```

Examples (from the u3 tests): `(defn emit! [F x] (vswap! (:code F) conj x))` →

```
effect 2 alloc,write-cell w:p0.code
own 2 b,s -> alias:0.code.@
```

`(defn hof [f xs] (mapv f xs))` → `effect 2 alloc latent=0` / `own 2 b,b -> fresh`.

## 3. The work, in dependency order

Steps 2, 3 and 5's parse / print functions are callable code: they go green on THE FAST LOOP (an `eval` of the form
into the dev image, its test called directly) — provided a session-compiled fn can call the analyzer's own entries,
most of which take four arguments (`vs-analyze form scope ns opts`): `docs/escape-analysis-ARCHAEOLOGY.md:57-60`
records `ArityException (4)` for a session fn calling a ≥4-argument fn (VERIFIED there 4:00 PM ET), and that a
redefined analyzer fn is not reached by the session's own compile, so the analyzer's own use of the new passes needs a
probe pair; and `docs/dynamic-link-abi.md` §3's `u.d0-8` row says the four-to-eight-argument members
"ride the next cut". Whether they are in the current dev image is NOT VERIFIED; if not, steps 2, 3 and 5 are gated on
the same probe pair as the rest. Everything that changes what the analyzer emits — steps 4, 6, 7, 8, 9
— is the analyzer's own compile, which THE SESSION does not reach (archaeology, "Notes from building on it", VERIFIED
2026-12-06): those need **one probe pair** (`vs build --link <work>`, [price:probe-pair], `docs/procedure.md` §1 step
7). Per rule 22 the probe pair is linked **once**, after steps 2–9 are all written and their fast-loop parts gated;
step 5's kernel half (the summary transport) needs a **landing** and is shared with unit 1.

1. **Measure** (rule 18). On the shipped pair: the allocation pins of `escape_analysis_test.vs` and the museum c16 rows
   (§5); `VS_ESC_TRACE=1` over `src/engine/emit-c/modc-vs/modi.vs` to record which lets ESC refuses and why (the
   census this unit must move); whether the q-vol / cell-map / v1 / v7 / mb7 probe files still exist anywhere (the
   archaeology's are not in this tree — NOT VERIFIED where they live). No code. Output: rows in
   `docs/receipts/2026-12-11-type-system-phase0/` (the coordinator's) or this unit's own receipt.
2. **Effect rows.** `eo-note-def!`, `eo-summary-of`, `eo-infer-source`, `eo-effect-of-form`, `eo-purity`,
   `eo-purity-of-form`, `row-of`; the intrinsic roster (kernel and host members a corpus def calls, e.g. `vs.core/rt-*`,
   `prog-h-*`, declared by hand with the label each carries — F1's `f1-qverdict` :7127-7140 is the precedent for
   `rt-typed-t` / `rt-struct-*`); masking for `:local` cells (needs step 3's classes). Files: analyzer.vs.
   Green: `u3_effect_rows_test.vs` deftests `representative-rows`, `cells-through-params-and-vars`,
   `latent-rows-instantiate-at-the-call`, `unknown-callees-are-any`, `a-frame-local-cell-is-masked`,
   `multi-arity-rows-are-per-arity`.
3. **Ownership summaries and classes.** `:own` in `eo-note-def!`; `eo-binding-classes`, `own-of`, `param-use`; the
   fixed point per recursive group. Files: analyzer.vs. Green: `u3_ownership_test.vs` (all deftests: they read
   summaries and classes and run the fns for Clojure's answers, which hold before and after).
4. **Purity clients** (probe pair). `f1-qverdict` / `f1-core-verdict` read the projection (§2.4);
   `vs.macros/purity-infer` is not changed (§2.4). Files: analyzer.vs. Green: `u3_effect_rows_test.vs`
   `purity-infer-answers-are-reproduced` and `the-deliberate-differences` (they call the projection directly, so they
   go green with step 2); the probe pair's part is F1's sites, pinned by `fold_fusion_test.vs` and
   `canonical_form_test.vs` answering as before.
5. **Record storage.** `eo-lines` / `eo-parse-lines` (fast loop; green: `summary-lines-round-trip`,
   `the-line-text-is-fixed`). The transport — the session dump row that carries a definition's summary lines from
   the analyzer to `units-of` (records.vs:1557) and `record-text` (:1886), the reader that serves a loaded record's
   summary to `eo-summary-of`, and the pair's table of corpus summaries for a user compile — is unit 1's (§6); unit 3
   adds its two lines to whatever unit 1 carries. If unit 1 lands without a transport, this step adds it: a kernel
   port (`boot.vs` `ses_unit`, beside the J rows at :15422) and `records.vs`, i.e. a **landing**, and a universe
   re-mint, since every record's digest changes.
6. **L21 as a client** (probe pair). `lu-use-call` :23542: an argument at a `:borrowed` position of a callee's summary
   is a READ (u = 1), for corpus callees always and for user callees outside THE SESSION (open question 2);
   `lu-fresh-name?` :23226 also answers true for a callee whose summary result is `:fresh`; A2's supersession
   (`lu-sup-op?`) also takes a call whose summary result is `[:reuse i]` at the loop local's position. `lu-noret` and
   `lu-fresh` stay as the fallback under `VS_OWN=0`. Green: `u3_in_place_test.vs`
   `drops-balance-through-a-user-callee` and `a-user-supersession-keeps-one-version`; regression: `lu_noret_test.vs`.
7. **ZH as a client** (probe pair). `zh-init-ok?` :12341 admits a seed that is a call whose summary result is `:fresh`
   (THE OWNED LOOP ACCUMULATOR and the reduce seed); `zh-read-ok?` :12404 admits the accumulator at a `:borrowed`
   position of a summarized callee; `zh-lin` :12655 admits `(h … acc …)` at a `[:reuse i]` position as a linear update,
   copying h once per root form as `h__zh` with that parameter transient (the existing NAME__zh mechanism), guarded by
   `zh-guard` :12451 on h's var. Green: `u3_in_place_test.vs` `an-owned-conj-chain-allocates-once`,
   `an-fbip-helper-updates-in-place`, `a-shared-seed-stays-persistent`.
8. **ESC as a client, interprocedural** (probe pair). Two root-form rewrites in `eo-walk-top`, both before ESC reads
   the let, so ESC's existing machinery (THE CELL MAP, THE UNSHARED CELL, THE CARRIED LOOP, `esc-zh-loop`) does the
   rest:
   - **THE CONSTRUCTOR SEEN.** A let binding `F (h a…)` or `F (assoc (h a…) :k e …)`, h a unit defn of this namespace
     (`agg-defs`, one arity, not dynamic / macro / twice defined / `--vs-redef`) whose body is a map literal and whose
     summary result is `:fresh`, becomes the literal with h's params bound by a let in front (and the `assoc`'s
     keyword pairs merged in, evaluated in Clojure's order: h's arguments, then h's body, then the assoc's values —
     the let binds each in that order). modi's `new-fn` (modi.vs:472) qualifies.
   - **THE STATE VECTOR.** In a let whose binding F is a map literal of cells and values and whose class is `:local`,
     a call `(h a… F b…)` that ESC would not inline, h a unit defn whose summary has F's position `:borrowed`, whose
     cell effects through that position name only keys of F's literal, and whose result is not an alias of F or of
     one of F's cells, is rewritten to a call of the instance `h__own<k>` (emitted once per namespace per key
     (h, F's key set), the `zh-caps-emitted` dedupe of `zh-cap!` :12430; keyed by definition, never by expression):
     `(defn h__own<k> [a… st b…] (let [F {:k0 (volatile! (nth st 0)) … :v (nth st j) …}] (let [r BODY] (assoc st
     0 @(:k0 F) … n r))))` — st a vector of F's values in key order, cells' contents in their slots, slot n the
     return value. At the call site the cells are read into a fresh `st`, the call answers st', its slots are written
     back with `vreset!` statements and slot n is the call's value: every mention of F there is a key read or a cell
     write, which THE CELL MAP and THE UNSHARED CELL already take. st is consumed and returned (`[:reuse]`), so where
     the caller's loop carries it ZH makes it a transient (step 7) and steady-state calls allocate nothing for it.
     The instance's own body is rewritten by the same passes when the spliced def is analyzed, so its callees get
     their own instances (recursion closes through the memo key). The site is guarded by `zh-guard` on every
     callee var it made an instance of; the fallback is the let as written.
   Refusals (the let stays as written, as ESC's do): F under a try whose catch / finally names F (ESC's THE TRY,
   :6647-6662, `esc-clause?` at :6655); F captured, stored, returned, sent to a thread, or at a `:shared` position; a callee whose source this
   compile does not hold. Green: `u3_cell_map_test.vs` (all deftests); regression: `escape_analysis_test.vs`,
   `unshared_atom_test.vs`.
9. **Redefinition** (probe pair, with step 8). A summary consumed at a site is guarded where the site copies a body
   (ZH, ESC, THE STATE VECTOR: `zh-guard`); L21 and F1 read user summaries only outside THE SESSION (open question 2).
   Green: `u3_cell_map_test.vs` `a-redefined-helper-runs-as-written`.
10. **Probe pair, then measure** (rule 22: its change list is steps 4, 6, 7, 8, 9, written before the link). Run the
    u3 tests and every pin of §1 on the probe pair with `VS_OWN` unset and with `VS_OWN=0`; take §5's rows. A row that
    does not move is reported with its named reason (rule 18), never relabelled.
11. **Landing.** The by-form build over the merged tree (CLAUDE.md, "The corpus is pinned to the landing"). Each u3
    test moves to `test/vs/` in the commit that turns it green (`test/xfail/type-system/README.md`).

## 4. The tests (`test/xfail/type-system/u3/`)

| file | gaps | deftests (what each asserts) | green at |
| --- | --- | --- | --- |
| `u3_effect_rows_test.vs` | TS-U3.1 TS-U3.2 TS-U3.8 | `representative-rows`: the label sets of arithmetic, `conj`, `println`, `throw`, `future`, a cell read / write through a param; `cells-through-params-and-vars`: `[:w [:p 0 :code]]`, `[:w [:g "u3.eff/counter"]]`; `latent-rows-instantiate-at-the-call`: `(mapv f xs)` latent `#{0}`, `(mapv inc xs)` `#{:alloc}`, a pure user defn's caller is pure; `unknown-callees-are-any`: a forward reference, a `^:dynamic` and a `^:redef` callee, a local call head; `a-frame-local-cell-is-masked`: q-vol's row has no cell label; `multi-arity-rows-are-per-arity`; `purity-infer-answers-are-reproduced`: an 18-form table, each row asserting `inferPurity`'s own answer and the projection's equality to it; `the-deliberate-differences`: the local call head and the masked cell; `summary-lines-round-trip`; `the-line-text-is-fixed`: emit!'s two lines exactly | steps 2, 4, 5 |
| `u3_ownership_test.vs` | TS-U3.3 TS-U3.6 | `param-modes-and-results`: borrowed / consumed / shared and fresh / reuse / alias / scalar on eight small defns; `a-recursive-group-reaches-a-fixed-point`; `binding-classes`: `:local` (a cell), `:read-sink` (a literal read, a map passed to a borrowing user callee), and the negatives `:shared` — captured by a closure, stored in an atom, passed to an unseen (declared, later defined) callee, returned, handed to a future, passed to a `^:dynamic` callee; `a-returned-binding-makes-a-fresh-result`; `own-of-and-param-use` (unit 5's contracts); `every-fn-answers-clojures` | step 3 |
| `u3_in_place_test.vs` | TS-U3.4 TS-U3.7 | `an-owned-conj-chain-allocates-once`: a loop seeded by a `:fresh` user call allocates no more blocks than the hand transient floor (+4); `an-fbip-helper-updates-in-place`: a `[:reuse 0]` helper carried in a loop, the same bound; `a-shared-seed-stays-persistent`: the seed read after the loop is unchanged and the loop allocates more than the floor; `drops-balance-through-a-user-callee` and `a-user-supersession-keeps-one-version`: `vs.memstat` laps, ≤ 64 B kept an iteration (lu_frees_test's bound, its rows' reason); `a-dropped-pairs-element-survives` | steps 6, 7 |
| `u3_cell_map_test.vs` | TS-U3.5 TS-U3.6 TS-U3.9 | `modi-shape-answers-clojures` (all shapes, all negatives); `the-modi-state-is-local`: `eo-binding-classes` gives F `:local` in the constructor-built, helper-threaded shape; `the-modi-shape-leaves-the-heap`: its 10,000 steps allocate under half of the captured twin's; `helpers-past-escs-reach`: a helper with loop / recur, a six-deep chain, a recursive helper, each under half its captured twin; `the-frame-local-rows-hold`: q-vol and the cell map `< 100` allocations for 10,000 writes (escape_analysis_test's own pins, kept); `shared-state-keeps-its-cells`: captured, stored, unseen callee — each allocates more than the local shape (a catch that reads F is pinned by its answer); `a-redefined-helper-runs-as-written`: under with-redefs of a helper, the rewritten site answers what its never-rewritten twin answers (whether with-redefs reaches a directly linked call is the ABI's question, analyzer.vs:23193-23194) | steps 8, 9 |

Each file's `ns` docstring says why it is red today: the functions of §2.4 do not exist, and the analyzer reads no
summaries. The allocation pins use the instruments the escape tests use (`vs.core/start-alloc-tracking` /
`stop-alloc-tracking`, core.vs:1333) and lu_frees_test's (`vs.memstat/lap!` / `lap-bytes`, memstat.vs:126, :139).
Relative pins ("under half the captured twin's", "no more than the transient floor + 4") are used where no measured
absolute number exists; the `< 100` pins are copied from `escape_analysis_test.vs`.

## 5. The measurements

| row | baseline (cited) | measures it | expected |
| --- | --- | --- | --- |
| q-vol, 2 M writes, wall | 9.94 s base → 1.84 s ESC probe pair (archaeology, "Results on the probe pair", 2026-12-06 6–7 PM ET, pair a5d029d199) | the archaeology's probe is not in this tree: unmeasured: phase 0 receipt | hold (ESC already in the shipped pair, VERIFIED ancestry above); a regression under `VS_OWN` unset fails the unit |
| cell map, two scalar volatiles, 2 M writes, wall | 17.48 → 0.81 s (same) | unmeasured: phase 0 receipt | hold |
| q-vol / q-cellmap-direct allocations, 10,000 writes | 9,871 → 9 and 9,653 → 14 (archaeology, same section) | `bin/vs test test/vs/escape_analysis_test.vs` (pins `< 100`) | hold |
| v1, v7 (a cell holding a collection, 1 M) | v1 15.4 → 12.6 s, v7 13.2 → 11.3 s (archaeology, "NOT FIRING / NO GAIN") | unmeasured: phase 0 receipt (probe not in tree) | move: the frame-local form now fires through `esc-zh-loop`; the row is re-measured, not claimed |
| mb7 modi, ns/op | 11,852 / 12,595 → 11,833 / 16,066 (archaeology, two rounds) | unmeasured: phase 0 receipt | move: THE CONSTRUCTOR SEEN + THE STATE VECTOR are what reach modi's real shape |
| whole modi, 300-program slice of core/list-vs.txt | base 45.9 / 39.4 / 27.9 / 29.9 s (archaeology) | unmeasured: phase 0 receipt (runner NOT VERIFIED in this tree) | move, outputs byte-identical (`diff -r`, as the archaeology ran it) |
| museum c16 atom_counter / atom_map_accum / atom_vec_conj, allocs per unit | 8.34 / 48.36 / 10.95 at size s, 9.43 / 49.53 / 11.66 at m (`test/perf/museum/results.tsv:290-295`, builder f7a16406d0478f27, 2026-11-30, before ESC) | `test/perf/museum/run.sh <tree> --only 'atom_' --sizes "s m" --fg` | re-measured on the shipped pair first (phase 0), then on the probe pair |
| compile cost of the inference | `t-edit` 0.556 s (`toolchain/prices.tsv:34`) | `toolchain/fast-loop <dev-image.wasm>` with the U3 section loaded, beside the same without | reported; no bar is set here (unit 1 sets the inference's) |

No time estimate is given for any step (rule 19).

## 6. Dependencies

- **Unit 1 → unit 3.** (a) The per-definition walk in call-graph order (strongly connected groups), so a callee's
  summary exists before its callers'; this unit's `eo-note-def!` runs in that walk. (b) Each value's type where it
  decides `:scalar` (an immediate holds nothing). (c) The summary transport: the session-dump row and record line
  placement that carry a definition's summary into `record-text`, the reader `eo-summary-of` uses for a loaded record,
  and the pair's table of corpus summaries a user compile reads (unit 2 already reads unit 1's table under the
  placeholder `vs.type-table`, `U2-unboxing.md:132`). Unit 3 adds two lines per arity to it (§2.5).
- **Unit 3 → unit 4.** The effect map of §2.1: unit 4 adds `vs.cap/capabilities` names to `:labels`, replaces `:io`
  with them, and reads `:latent` for `eval`'s ceiling. The line grammar admits a capability name as a label (no space
  or comma in any of the 35 names, cap.vs:18-55).
- **Unit 3 → unit 5.** `row-of`, `own-of`, `param-use` with unit 5's contracts (`U5-fused-pipelines.md` §2.1); the
  silent row is `#{:alloc}` or `#{}`; a `:fresh` sink seed is `:owned`.
- **Unit 3 → unit 6.** The meaning of `:borrowed` / `:consumed` / `:shared`, of `[:reuse i]`, and of masking, as
  definitions for ownership soundness (PLAN §6 theorem 2); THE STATE VECTOR and THE CONSTRUCTOR SEEN as rewrite rules
  for theorem 3.
- **Unit 3 → unit 7.** `:alloc` and the ownership summary feed the allocation bounds and the "balanced" claim.
- **Unit 3 → unit 8.** ESC's refusal walk, THE SEEN CALLEE's depth-4 inlining, ZH's `zh-read-ok?` / `zh-init-ok?`
  shapes, L21's `lu-noret` / `lu-fresh` tables and `purity-infer`'s roster walk are what unit 8 retires once the
  ownership rewrites carry their pins.
- **Outside the plan.** PLAN §9 point 5's `lk_dredef` fix: a session fn of four or more arguments has no row and its
  redefinition reaches no caller (`docs/dynamic-link-abi.md` §3, the `u.d0-8` row). THE STATE VECTOR keeps each
  instance's arity equal to its definition's (F's slot becomes st's), so it adds no call past three arguments that the
  source did not have.

## 7. Open questions

1. **Where the code lives.** A section of `analyzer.vs` (this spec) or unit 1's file. Recommend the analyzer section:
   all four clients are analyzer sections, and a second new corpus file would be a second corpus addition to land.
   If unit 1 puts its inference in a new file, move the section there in the same landing and keep the public names.
2. **User summaries in THE SESSION.** L21 today reads only corpus summaries because a session never re-frames an
   installed dependent (analyzer.vs:23548-23551). Recommend: in THE SESSION, read user summaries only at sites that
   copy a body and carry `zh-guard`; L21's drops and F1's verdicts read user summaries only in a whole-program compile
   (`vs run`, `vs build`), where the provenance rule recompiles callers when a summary changes. Revisit when the
   session re-frames dependents.
3. **THE STATE VECTOR's cost when the caller does not carry st in a loop.** Then st is one fresh block per call,
   dropped at its last use (L21 A1). Recommend measuring it on the hand gate (step 1's modi census) before choosing
   between the vector and spreading the slots as parameters; the vector is the default because it keeps arities
   unchanged (§6, outside the plan).
4. **`^:pure` / `^:impure` marks.** Recommend honouring them in the projection as today (trusted), and recording an
   inferred row that contradicts a `^:pure` mark in `VS_OWN_TRACE`; units 4 and 7 make declared marks checked
   ceilings.
5. **`:read-cell` of a cell the frame does not own.** Recommend "unknown" in the projection (both existing inferences
   answer so for `deref`), and unit 5's rule 3 already admits it for the reducing fn.
6. **A cell's collection held across a non-loop call.** THE STATE VECTOR makes the content a value; ZH makes it a
   transient only where a loop carries it. Recommend no further rewrite here: a straight-line chain of helper calls is
   FBIP through `[:reuse]` (step 7) already.

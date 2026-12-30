# U5 — Fused pipelines: the skeleton

Written 2026-12-11 (ET) on valuescript main `73cc31ba0f2`, branch `claude/brave-babbage-fnyrq0`, for unit 5 of
[`PLAN.md`](PLAN.md). Every file:line below was read this session. Nothing here was run: no number in this document is a
measurement of mine, and every baseline is cited or marked "unmeasured: phase 0 receipt". The tests are
`test/xfail/type-system/u5/*_test.vs`; the gap ids are `TS-U5.1` … `TS-U5.6`.

## 0. The unit in one paragraph

A pipeline is a source, a list of stages and one sink, written in any of Clojure's spellings: `(into [] (comp (map f)
(filter p)) xs)`, `(->> xs (map f) (filter p) (reduce +))`, `(transduce xf rf init xs)`, a `sequence` or `eduction`
reduced once, a lazy chain read by one terminal in the same form. Unit 5 compiles each one to **one loop**: the source
read by a cursor its type chooses at compile time, every stage inlined into the loop body, `reduced` carried as a local
tag, and **no allocation but the sink's** (and whatever the program's own stage fns build). Fusion is decided from
types, not head names: unit 1 says what the source and the stage fns are, unit 3 says whether each stage's effect row
lets fusion reorder it against the chunked lazy order, and whether the sink's accumulator and the source value are
owned. Every fused site emits a **certificate**, the list of fusion laws applied with their instantiations, which unit
7's checker replays and whose laws unit 6 proves over VsM. Unit 5 builds on the fused fold that exists (analyzer.vs F1
and its emitter in macros.vs); it does not retire any shape pass (that is unit 8).

The plan's row, verbatim (`PLAN.md` §8):

> | 5 | **Fused pipelines** (§5) | the pipeline table of the transducers doc re-measured | 9–14 µs and 1.2–2.1 KB per element → the loop floor plus the sink's own cost |

## 1. What exists today

### 1.1 The fused fold, F1 (the thing U5 grows from)

F1 is a shape pass that already fuses most of §5's spellings into one loop. U5 keeps its walk and emitter and replaces
its *gates* (purity by head names, cursor by run-time door) with typed decisions.

| piece | where | what it does today |
| --- | --- | --- |
| the hook order | `src/vs/analyzer.vs:16324-16351` (`auto-walk-analyze`) | per root form: KSR → F5 / F6 C9 → ZH (which holds zh-sp) → **F1** (`f1-walk-top`, :16349) → the `->>` arrow walk (:16351) → `vs-analyze` |
| the trigger and gates | `analyzer.vs:6951-6990` (the F1 header) | sites: `(reduce F INIT CHAIN)`, `(transduce XF F INIT X)`; THE SYMBOL CHECK; THE PURITY GATE ("reduce only … transduce … needs no gate", :6986-6987); `VS_F1=0` (:6988-7000) |
| purity | `f1-purity` :7346, `f1-arg-purity` :7376, `f1-step-pure?` :7703 | a namespace-aware head-name inference; a call of a local is unknown |
| step kinds | `f1-step-kind` :7678 (map filter remove keep), `f1-step-kind-x` :7690 (+ take-while take take-nth map-indexed mapcat) | |
| site readers | `f1-site0` :7855, `f1-site` :7984 (the plain-source gate :7959, mapcat gate :7971), `f1-view-site` :7751 (reduce over `eduction` / `sequence`), `f1-into-form` :7785 (`(into [] XF X)` → `(persistent! (transduce XF conj! (transient []) X))`), `f1-transduce3` :8452, `f1-into2` :8469, `f1-sink` :8514 (count / first / some; "Not vec", :8503), `f1-reduce2` :8554 | a site is the vector `[mode F INIT kinds fns X]` |
| the walk | `f1-walk` :8823, `f1-walk-top` :8887; `par-or-emit` :8819 → `f1-emit` :8363 | not entered: quote / `no-fuse` / `is` / `are` / `assert` / a user macro call (:8831-8837); so a site inside a `deftest` body is never walked |
| the emitter | `src/vs/macros.vs:3215-3246` (THE SPEC: `[mode F INIT kinds fns X direct k helper bodies]`), `auto-walk-fold` :3951 | one site = a chain of **run-time doors** (:3994-4003): `prog-h-line-parts` (arm 1), `rt-indexed?` (arm 2, `-f1-arm2` :3840), `rt-range-parts` (arm 4), else the seq walk (arm 3, `-f1-arm3` :3856); BODY per stage (`-f1-body` :3688); BETA of fixed-arity fn literals (:3244-3246) |
| early exit today | `macros.vs:3239-3242` | the last step is `(let [a (F acc v)] (if (reduced? a) (unreduced a) (recur nxt a)))`: a `reduced` answer is an RDCD frame tested after every call of F |

### 1.2 The other passes U5 meets

- **THE COUNTED RANGE**, `analyzer.vs:5828-5896` (arm at :6826): `(doseq [B (range N)] …)` is a counting loop; MEASURED
  there 6,468 → 12.2 ns and 5.57 → 0 allocations a unit (its header, :5838-5840).
- **THE LINE SOURCE**, `analyzer.vs:5785-5827` (arm at :6823): a `(line-seq x)` consumed by reduce / transduce / into /
  run! / doseq reads the reader's lines straight off its stream.
- **zh-sp, THE LAZY SPINE**, `analyzer.vs:12907-12918` (site `zh-sp-site` :13338): a singly-consumed lazy chain is
  rewritten to releasing variants so the walk frees as it goes. It runs inside ZH, before F1.
- **F6 C9**, `analyzer.vs:11212-11228`: the automatic parallel reduce site; it runs ahead of F1 and rebinds the source
  (the note at `f1-view-chain`, :7804-7810). U5 must keep C9's ordering (C9 reads the stages' purity through
  `f1-step-pure?`, :11220).
- **The `->>` hook**, `analyzer.vs:6887-6950` (THE WHOLE-PROGRAM HOOK) and `macros.vs:2988` (`expand-auto-thread-last`):
  a reduce-shaped `->>` is claimed by F1 (with its purity gate); every other `->>` becomes `auto>>`, whose grouping
  `transducify-thread` (`macros.vs:2792`) asks `is-transducible?` (:8901), a head-name test with **no purity read**.
- **`purity-infer`**, `macros.vs:8837`: reads names without their namespace (F1's own note, analyzer.vs:6979-6982).

### 1.3 The run-time library the loop calls into

- `reduce`: `src/vs/core.vs:7400` (`prog--reduce--3`; a generator carrier by kind at :7381, a map by
  `prog-h-reduce-map` :7507, a string / list by kernel rows); `rt-range-parts` :7282.
- `reduced` is already a tag frame: a one-slot FORM of typekey 'RDCD', `core.vs:7538-7543`; the tally frees it as a
  value form (the comment at :7521-7522).
- `transduce`: `core.vs:15157` → `prog-h-transduce` :15167 (the composed step reduced natively; the stage runner
  `prog-h-hof-xfstep` :7851 over `prog-h-hof-xfprep` :7794). `sequence/2` :8319 (the view, `prog-h-lzxfpull` :8125,
  `prog-h-lzxf` :8141); `into/3` :8327; `eduction` :15223.
- **The map's step, no MapEntry copy for `reduce-kv`**: `program_runtime.vs:94373-94382` (`rt_map_reduce_kv`, mode 0
  `(f acc k v)`, mode 1 `(f acc entry)` mints a MapEntry per step with `ment`), over `hamt.vs:3093-3120`
  (`hm_cur_init` / `hm_cur_next`: each step mints the key image; the cursor is a 512-byte call-local work block).
- **The builder a sink fills**: `rt-accnew` `program_runtime.vs:29979`, `rt-accpush` :29980, `rt-accvec` :29984
  (`accvec` :23786: one `vec_from_offs` over the slots), **`rt-acc-sized`** :30768 ("a fresh EMPTY builder whose data
  block has room for n items … never zeroed") — preallocation needs no kernel change. `transient` of a vector is
  `(prog-h-cat (rt-accnew) c)` (`core.vs:14618-14620`); `persistent!` :14633.

### 1.4 What is stale in the cited baselines

The plan's row cites `docs/transducers-from-the-ground-up.md` §0 item 3, measured 2026-11-05 on pair `e000a1ff8`.
Since then F1 fuses `transduce`, the reduced view and `(into [] XF X)` (`test/vs/tatwd_d3_bars_test.vs:1-9`), the doc's
own D3 table re-reads `sequence` at 14,026 ms and `transduce` at 5,667 ms for 10^6 on CP17
(`transducers-from-the-ground-up.md:861`), and `reduce` over a map no longer copies the entries (§1.3). So the 9–14 µs
/ 1.2–2.1 KB band is the 2026-11-05 tree's; the current rows are **unmeasured: phase 0 receipt**.

## 2. Interfaces

### 2.1 What U5 consumes (owners: U1, U3; the names are theirs to fix)

U1's and U3's specs (`docs/type-system/U1-*.md`, `U3-*.md`) were not present when this was written. U5 needs exactly
these facts; whatever names U1 and U3 publish replace the placeholder names here, with the same contracts.

| fact | owner | placeholder | contract U5 relies on |
| --- | --- | --- | --- |
| the type of a form at a walk position | U1 | `(ty-of form env)` | a type term, or `Any` with a reason. U5 reads: `Vec a`, `List a`, `Map k v` (a plain hash map, `prog-h-kv-map?`'s class, `core.vs:7500`), `SortedMap`, `Set a`, `Str`, `Range Long` with its three parts when they are forms, `LineRange`, `LazySeq a`, `Gen kind`, and class membership `Counted`, `Reducible` |
| a stage fn's identity | U1 | the type of `(map f)` carries `f`'s identity (PLAN §5 "the defunctionalized form") | a qualified var, a fn literal (its form), or `:local` |
| a fn's effect row | U3 | `(row-of fn-form env)`; a callee's from its record summary | a set over `#{:alloc :read-cell :write-cell :throw :io :spawn}` plus capability labels (U4); `#{}` is pure |
| ownership of a value at a use | U3 | `(own-of form env)` | `:owned` (fresh, this use is its only one), `:borrowed` (read here, held by another), `:shared` (escapes: returned, stored, captured, used twice, passed to an unknown callee) |
| a parameter's use in a fn literal | U3 | `(param-use fn-form i)` | `:borrowed-read` when the parameter is only read (destructured, `key`, `val`, `nth` 0 / 1, `first`, `second`), else `:escapes` |
| unboxed element and accumulator locals | U2 (soft) | the rung's class codes today | a Long / Double local stays a wasm local; until U2 lands, the rung (`jit_wasm.vs`) keeps F1's numeric accumulator unboxed as today (analyzer.vs `f1-nored-f` :7835) |

### 2.2 The pipeline IR (owner: U5; `analyzer.vs`, a new section "THE PIPELINE (U5)" after `f1-walk-top`, :8887)

One site is one map. It is the analyzer's working value **and** the certificate's body.

```clojure
{:vs/pipeline 1
 :site    3                            ;; f1-sites' number in its top-level form (analyzer.vs f1-emit :8382)
 :ctx     :into                        ;; :reduce :reduce2 :transduce :into :count :first :some :every :view-reduce :run
 :source  {:form xs :cursor :vec :type (Vec Long) :counted :static}
          ;; :cursor  :vec :range :map-kv :str :list :lines :gen :seq :dispatch
          ;; :counted :static | :run-time | false
 :stages  [{:kind :map    :fn clojure.core/inc :row #{} :keeps-count true}
           {:kind :filter :fn clojure.core/even? :row #{} :keeps-count false}]
          ;; :kind  :map :filter :remove :keep :mapcat :take :take-while :take-nth :map-indexed
          ;; :fn    a qualified symbol, (fn …) as written, or :local
 :sink    {:kind :vector :rf clojure.core/conj! :init [] :owned true :prealloc :none :completion false}
          ;; :kind     :scalar :vector :set :map :none (a read-only consumer, §2.6)
          ;; :prealloc :source-count | :if-counted | :none
 :exit    :none                        ;; :none | :tag (reduced is a local) | :frame (an RDCD frame tested per call)
 :legal   {:context :element :rule :element-context}
          ;; :context :element (transduce, into/3, eduction reduced, run!) | :chunked (a lazy chain, sequence)
          ;; :rule    :element-context | :silent-stages | :throwing-stages-silent-rf
 :laws    [[:law/cursor {:kind :vec}]
           [:law/reduce-map {:stage 0}]
           [:law/reduce-filter {:stage 1}]
           [:law/into-transient {}]
           [:law/owned-sink {:premise [:owned :sink]}]]}
```

A refused site is `{:vs/pipeline 1 :site k :refused <reason> :form <form>}`; the reasons are `:impure-stage` (with
`:stage i :row …`), `:shared-source`, `:unknown-step`, `:shadowed-head`, `:no-fuse`; as built (§8) also
`:take-not-positive` and `:take-count`, each with `:stage i`.

### 2.3 Functions U5 adds (owner U5, all in `analyzer.vs` unless named)

| function | hooks into | does |
| --- | --- | --- |
| `pl-on?` | read like `f1-on?` (`analyzer.vs:6992`) | `VS_PIPE=0` turns the typed planner off: every site takes F1's path exactly as today (the A/B switch for §5's measurements) |
| `pl-plan [site locals ns env]` | called from `f1-walk` (:8823) where it now calls `f1-site` / `f1-into-form` / `f1-sink` / `f1-reduce2` / `f1-transduce3` / `f1-into2`; their readers stay the syntax front | builds the IR of §2.2 from F1's site vector plus U1's and U3's facts, or a refusal |
| `pl-cursor [x env]` | U1's `ty-of` | the source's `:cursor` and `:counted` (§2.4) |
| `pl-legal [ir env]` | U3's `row-of` | the legality rule (§2.5); replaces `f1-step-pure?` (:7703) **on the U5 path only** (C9 keeps calling `f1-step-pure?` until unit 8) |
| `pl-sink [ir env]` | U3's `own-of` | the sink rules (§2.6) |
| `pl-exit [ir]` | — | `:tag` when F is a beta-reducible fn literal whose `(reduced e)` calls are all in tail position, else `:frame` (§2.7) |
| `pl-laws [ir]` | — | the certificate's `:laws` (§2.8), in application order |
| `pl-spec [ir]` | `f1-emit` (:8363) | F1's SPEC plus three trailing elements: `cursor` (a string), `sink` (a vector form), `exit` (a string); F1's ten stay where they are |
| `pl-why-off! [reason detail]` | `f1-why-off!` (:7655), under `VS_RUNG=why` | prints `PIPE-OFF <qualified-top> <reason> <detail>` |
| `pipeline-explain` (a macro, `macros.vs`, beside `expand-auto-explain` :1488) | the U5 walk | `(pipeline-explain FORM)` answers, quoted, the vector of the IR maps of every site in FORM, in walk order, as the walk plans them at that position — FORM is never evaluated. Unwalked (a compiler namespace, `VS_PIPE=0`), it answers `[{:vs/pipeline 1 :refused :not-walked}]`. The walk's trigger (`f1-has?`, :7597) also fires on a form holding it |
| `auto-walk-fold` (`macros.vs:3951`), extended | — | reads the three new SPEC elements: one arm per known cursor, the door chain (:3994-4003) only for `:dispatch`; the sink's builder; the exit tag (§2.9) |
| record line `pipeline <k> <edn>` | the record channel U1 defines for its summary lines (`src/vs/toolchain/records.vs:1886`, `record-text`, is where every record line is written) | one line per fused or refused site of the definition, in site order, the IR map printed on one line |

### 2.4 Cursors, by the source's type

| U1 type of the source | `:cursor` | loop | `:counted` |
| --- | --- | --- | --- |
| `Vec a` | `:vec` | arm 2 alone: count hoisted, `(nth s i)` (`-f1-arm2`, macros.vs:3840). As written 2026-12-18 (§8, unbuilt): arm 2 behind one `rt-indexed?` test, arm 3 behind it | `:static` |
| `(range A E S)` written in the site, Long parts | `:range` | the counting loop over the forms A, E, S — **no carrier is built** (THE COUNTED RANGE's shape, analyzer.vs:5830-5834) | `:static` |
| `Range Long` as a value | `:range` | arm 4 alone, `rt-range-parts` read once (core.vs:7282) | `:static` |
| `Map k v` (plain hash) | `:map-kv` | §2.10 | `:static` |
| `Str` | `:str` | the kernel walk `rt-reduce-str` with the fused body as its fn (core.vs:7437) | `:static` |
| `List a` | `:list` | `rt-reduce-list` likewise (core.vs:7439-7440) | `:static` |
| `LineRange` | `:lines` | arm 1 (F1's helper, unchanged) | false |
| `Gen :iterate` written `(iterate f x)` in the site, f silent | `:gen` | `(loop [x X …] … (recur (f x)))` — no carrier | false |
| `LazySeq a`, other generators | `:seq` | arm 3, the seq walk | false |
| `Any`, a type variable (a defn's parameter at its generic entry) | `:dispatch` | F1's door chain as today | `:run-time` |

### 2.5 When fusion is legal

Fusion changes when a stage runs relative to the reducing fn: a lazy chain over a chunked source realizes 32 source
items of `(map g …)` before F sees the first (`test/vs/pkt_a4_lazy_test.vs:52-61` pins it). Let *silent* be an effect
row within `#{:alloc}` (a fresh allocation nobody else can see).

1. **Element contexts need no gate.** `transduce`, `into` with a transducer, `run!` with one, and a reduce of an
   `eduction` apply the stages to one element at a time in Clojure too (F1's own reading, analyzer.vs:6986-6987, :7744-7745).
   `:rule :element-context`.
2. **A chunked context fuses when every stage is silent** — then whatever F does, no observer can tell how far ahead
   the stages ran. `:rule :silent-stages`.
3. **A chunked context fuses when every stage's row is within `#{:alloc :throw}` and F's row is within
   `#{:alloc :read-cell}`** — the first exception thrown is the same element's in both orders, and F cannot throw or
   write first. `:rule :throwing-stages-silent-rf`. That reason holds only for a pipeline that reads its whole
   source: as written 2026-12-18 (§8, the second entry of that date; unbuilt) the rule is not given to a pipeline
   with a `take` or `take-while` stage, or to an F that is not proved never to answer `reduced`.
4. Otherwise the site is refused `:impure-stage`, and runs as written: the lazy chain keeps Clojure's chunk order.
5. The non-reduce `->>` (`auto>>`, macros.vs:2988) takes the same rule: a chain whose stage rows fail rule 2 or 3 is
   left as plain threading, because `sequence` buffers 32 **outputs** where the lazy HOFs realize 32 **source items**
   (`transducers-from-the-ground-up.md` §5.3, `pkt_a4_lazy_test.vs:52-61`). Today `transducify-thread` fuses it by
   head name (`is-transducible?`, macros.vs:8901).
6. `no-fuse`, a user macro call, `is` / `are` / `assert` are not entered (as `f1-walk`, :8831-8837).
7. **The rows are unit 3's, and so is their one assumption** (coordinator ruling to unit 3, mailbox out/u3.md
   2026-12-12 2:19 AM ET, "a comparison is a read"): a lookup in a sorted root, or a `get` / `contains?` on a hash
   map whose keys are a deftype, reads as a read, on Clojure's contract that a comparator, `-equiv` and `-hash` are
   pure. Rules 2 and 3 inherit it: a stage whose only effect hides in a comparator or a key's `-equiv` / `-hash`
   reads silent, and fusion reorders it as it would any silent stage. The type system does not check that contract;
   this unit adds no check of its own. (Unit 4 charges such a fn's capabilities where it is handed to the root, as
   a fn escaping into data — out/u4.md 2:19 AM ET.)

### 2.6 The sink

| sink | when | allocation |
| --- | --- | --- |
| scalar: `reduce` / `transduce` with a scalar F, `count`, `first`, `some`, `every?` | always | none: the accumulator is a local (unboxed per U2; today the rung, `f1-nored-f`) |
| `:vector`: `(into T XF X)`, `(into [] CHAIN)`, `mapv`, `filterv`, `(persistent! (transduce XF conj! (transient T) X))` | T's value is `:owned` (an empty or literal vector, or a fresh call result) — the builder never escapes, so `transient` / `persistent!` are elided (`:law/owned-sink`) | one builder: `(rt-acc-sized n)` when `:counted` is `:static` and every stage keeps the count (`map`, `map-indexed`), `(if (counted? s) (rt-acc-sized (count s)) (rt-accnew))` when `:run-time`, else `(rt-accnew)`; then `rt-accpush` per output and one `rt-accvec`. A non-empty T seeds it as `transient` does (`prog-h-cat`, core.vs:14620); T's metadata is put back as `into` does |
| `:set`, `:map`: `(into #{} …)`, `(into {} …)`, `frequencies` | as `:vector` | one transient set / map, `persistent!` once |
| `:none`: a sink read only once by `count` or by another pipeline (`(count (into [] XF X))`, `(mapv f (filterv p X))`) | the inner sink is `:owned` and its one consumer only reads it | the outer pipeline's sink alone (`:law/sink-source`); this is PLAN §5's "a sink whose consumer only reads it may not be built at all" |
| T `:shared`, or a sink U5 does not know | — | refused; F1 / the library as today |

The claim, stated exactly: **allocations(pipeline, n) = allocations(sink over the same outputs) + Σ allocations of the
program's own stage-fn bodies**. PLAN §5 states it without the second term; a stage fn that builds a value
(`(mapcat (fn [i] [i i]))`, `partition-all`'s chunks: Table C rows `mapcat-xf`, `partition-all-xf`) allocates by its
own body, and the certificate's stage rows say so.

### 2.7 Early termination

- `take n`, `take-nth`, `map-indexed`: a counter local (F1's counted steps, analyzer.vs:7694-7697).
- `take-while`, `first`, `some`, `every?`: the loop exits with the accumulator / value.
- A beta-reducible F (`-f1-beta`, macros.vs:3275) whose `(reduced e)` occurrences are all in tail position: each
  becomes the loop's exit with `e` — no RDCD frame is built and nothing is tested per element (`:exit :tag`,
  `:law/reduced-tag`).
- Any other F: today's test after each call (`:exit :frame`, macros.vs:3239-3242).
- `transduce`'s completion `(F r)` runs exactly once after an early exit, as `prog-h-transduce` does (core.vs:15151-15153).

### 2.8 The certificate (for unit 7's checker and unit 6's laws)

The `:laws` vector of §2.2: `[law-name instantiation]` pairs, in the order the planner applied them, each
instantiation naming the stage index, the cursor kind, or the premise it rests on. A premise is a fact unit 7 re-checks
against the record summaries: `[:row <stage-i> <row>]`, `[:owned <binding-or-:sink>]`, `[:borrowed-read <fn> <param>]`,
`[:counted <static|run-time>]`, `[:context <element|chunked>]`. The law names, one theorem each for unit 6:

| law | statement (over the reduce form; `rf` the downstream step) | premise |
| --- | --- | --- |
| `:law/cursor` `{:kind k}` | `(reduce rf i s)` = the loop over `k`'s cursor of `s` | `s : k`'s type |
| `:law/thread-last` | `(->> x f…)` = its thread-last expansion | syntactic |
| `:law/transduce` | `(transduce xf f i c)` = `(f (reduce (xf f) i c))` | — |
| `:law/xf-comp` | `((comp a b) rf)` = `(a (b rf))` | — |
| `:law/reduce-map`, `-filter`, `-remove`, `-keep`, `-mapcat`, `-take`, `-take-while`, `-take-nth`, `-map-indexed` | `(reduce rf i (map g c))` = `(reduce (fn [a x] (rf a (g x))) i c)`, and so on per kind | the legality rule of §2.5 for a chunked context |
| `:law/view-reduce` | `(reduce rf i (eduction xf… c))` / `(sequence xf c)` reduced once = `(transduce (comp xf…) (completing rf) i c)` | `sequence`: rule 2 or 3 |
| `:law/beta` | a fixed-arity fn literal applied = its `let` | `-f1-beta`'s conditions |
| `:law/reduced-tag` | a tail `(reduced e)` of an inlined rf = the loop's exit with `e` | `:exit :tag` |
| `:law/into-transient` | `(into T xf c)` = `(persistent! (transduce xf conj! (transient T) c))` (Clojure 1.12 into/3) | T editable |
| `:law/owned-sink` | `transient` / `persistent!` of a builder no one else holds = the builder itself | `[:owned :sink]` |
| `:law/prealloc` | a builder's initial capacity is unobservable | — |
| `:law/entry-elide` | `(g (map-entry k v))` = `g'` of `k v`, `g'` reading the key and value directly | `[:borrowed-read g 0]` |
| `:law/sink-count`, `-first`, `-some`, `-every`, `:law/reduce2` | F1's rewrites (analyzer.vs:8495-8501, :8438-8448) | — |
| `:law/sink-source` | a pipeline whose source is an owned sink read once = one pipeline | `[:owned <inner>]` |

### 2.9 The emitted loop

`auto-walk-fold` emits, for a known cursor, exactly one of today's arms with the door removed:

```clojure
;; :vec, sink :vector, :prealloc :source-count, stages [map g] — before the door chain, after:
(let [s X n (count s)]
  (vs.core/rt-accvec
    (loop [i 0 b (vs.core/rt-acc-sized n)]
      (if (< i n)
        (let [x (nth s i) y (g x)] (recur (inc i) (vs.core/rt-accpush b y)))
        b))))

;; :range written (range E), sink scalar +, stages [map g, filter p], exit :tag for F a literal
(let [e E]
  (loop [x 0 acc INIT]
    (if (< x e)
      (let [y (g x)] (if (p y) (recur (inc x) (+ acc y)) (recur (inc x) acc)))
      acc)))
```

BODY per stage is `-f1-body`'s (macros.vs:3688) unchanged; `:exit :tag` replaces the last step's `(reduced? a)` test
with the beta-reduced F whose tail `(reduced e)` positions are written as the loop's value `e`.

### 2.10 The map cursor

Step 5a (no kernel change): a `:map-kv` source whose first stage fn (or F, for a step-less reduce) reads its entry
parameter `:borrowed-read` is emitted as `(vs.core/rt-map-reduce-kv (fn [acc k v] BODY) INIT s 0)` — mode 0, the kernel's
cursor, no MapEntry (program_runtime.vs:94373-94382); the entry's destructuring / `key` / `val` / `nth 0 1` in the stage
read `k` and `v`. One call of the body a step remains. Any other stage keeps the entry: mode 1, one MapEntry a step
(an entry that escapes into the sink must be one: `(into [] (map identity) m)` answers MapEntries).

Step 5b (a kernel landing, only if 5a's measured row says the per-entry call is the remaining cost): export the
cursor (`hm_cur_init` / `hm_cur_next`, hamt.vs:3108-3120) to programs so the body is inlined. The cursor block is
today a call-local work block (program_runtime.vs:94377-94378, rule 12); an inlined one lives across user code that
can throw, so it must be a value the scope frees (a FORM kind with a tally row, as RDCD has), never a scratch the throw
leaks — open question 3.

## 3. The work, in dependency order

Steps 1–8 are one change list to `analyzer.vs` and `macros.vs`, frozen before one probe pair (rule 22;
`docs/procedure.md` §1; THE SESSION does not reach the analyzer's own compile, `docs/escape-analysis-ARCHAEOLOGY.md`
"Notes from building on it"). A step marked *Probe pair* reaches the compiler only through it; each step names the
test it turns green **on that probe pair**. A step whose test stays red there is a named producer defect, fixed before
the landing, not a second build planned in advance (rule 22). The landing follows the probe pair. Step 9 is a separate
kernel landing and is optional. Step 0 (`VS_PIPE` unset) reads F1's current rows because `VS_PIPE` does not exist
until step 1; after the probe pair, `VS_PIPE=0` reproduces them.

0. **Measure** (no code). Run the restored benches `test/perf/pipelines/xf_bench.vs`, `xf_bench2.vs`, `xf_bench3.vs`
   (the coordinator restores them from `ebbdac9e7:bench/xf/`) on the current pair, with `VS_PIPE` unset (= F1 today)
   and the rows in §5; add the two rows U5's bar needs: `sink-alone` (the outputs of `into-xf` pushed into one builder,
   sealed once) and `sink-alone-sized`. Record them in `docs/receipts/2026-12-11-type-system-phase0/`. Expected delta:
   stated from this measurement, rule 18.
1. **The IR and the explain macro.** `pl-plan`, `pl-cursor` (reading U1's `ty-of`; `:dispatch` when U1 answers
   `Any`), `pl-laws`, the IR of §2.2, `pipeline-explain` and the trigger. No emission changes: every site still
   lowers through F1. Green: `u5_certificate_test.vs` the-ir-names-source-stages-and-sink, any-source-dispatches.
   *Probe pair.*
2. **Legality from effect rows** (§2.5): `pl-legal` over U3's `row-of`, in place of `f1-step-pure?` on the U5 path;
   the `auto>>` grouping (`transducify-thread`, macros.vs:2792) asks the same rule through a predicate the analyzer
   passes. Green: `u5_legality_test.vs` an-impure-stage-keeps-the-chunked-order, an-element-context-interleaves,
   a-threaded-chain-with-an-impure-stage-realizes-a-chunk; `u5_certificate_test.vs` impure-stages. *Probe pair.*
3. **One arm per cursor** (§2.4, §2.9): `pl-spec`'s cursor element; `auto-walk-fold` emits the one arm; `(range …)`
   and `(iterate f x)` written in the site build no carrier. Green: `u5_early_exit_test.vs`
   early-exit-costs-what-it-reads; `u5_sink_only_test.vs` scalar-sinks-allocate-nothing-an-element. *Probe pair.*
4. **The sinks** (§2.6): owned builder, `rt-acc-sized`, the set / map sinks, the read-only consumer. Green:
   `u5_sink_only_test.vs` the-vector-sink-is-the-only-allocation, a-set-sink-builds-one-set,
   a-read-once-sink-is-never-built.
   *Probe pair.*
5. **The map cursor, step 5a** (§2.10): `:law/entry-elide` over U3's `param-use`. Green: `u5_map_entries_test.vs`.
   *Probe pair.*
6. **`reduced` as a tag** (§2.7): `pl-exit`, the emitter's tail rewrite. Green: `u5_certificate_test.vs`
   reduced-is-a-tag-for-a-literal-rf; `u5_early_exit_test.vs` a-literal-rf-stops-without-a-frame. *Probe pair.*
7. **Laziness**: a let-bound chain whose one use is one terminal in the same form is a site (U3's `own-of` answers
   `:owned`; PLAN §5 "a lazy chain read by one terminal in the same form"); a source `:shared` by U3 (returned, stored,
   captured, read twice) is refused `:shared-source` and the chain is the library's, untouched. Green:
   `u5_legality_test.vs` an-escaping-lazy-seq-stays-lazy; `u5_certificate_test.vs` an-escaping-source-is-refused.
   *Probe pair.*
8. **Certificates into records**: the `pipeline` record line through U1's channel. Green: unit 7's record check
   (TS-U5.6), not a VS test. *Landing* (the records of every fused definition change).
9. **Optional kernel landing, step 5b** (§2.10), only on step 0's / step 5's measurement.

## 4. The tests

All under `test/xfail/type-system/u5/`. Every site sits in a top-level `defn`: the walk enters a defn's body, never a
`deftest`'s or an `is`'s (`analyzer.vs:8831-8837`; `tatwd_d3_bars_test.vs:40`). Allocation counts use
`vs.core/start-alloc-tracking` / `stop-alloc-tracking` (`core.vs:1333`), as `test/vs/escape_analysis_test.vs` does.
Per-element claims are made as differences between two sizes, so a call's constant cost cancels; the outputs stay below
4,096 so no number box enters a count (the box table, `transducers-from-the-ground-up.md` §4.4 item 3).

| file | gap | deftest | asserts | green at step |
| --- | --- | --- | --- | --- |
| `u5_sink_only_test.vs` | TS-U5.1 | the-vector-sink-is-the-only-allocation | `(into [] (comp (map inc) (filter even?)) v)` and `(into [] (map inc) v)` allocate exactly what `sink-alone` (the outputs pushed into one builder, unsized / sized, sealed once) allocates, per element and within 4 blocks absolutely | 4 |
| | | scalar-sinks-allocate-nothing-an-element | `reduce +` over map / filter, the `->>` two-arity reduce, `transduce`, `count`, `some`: 0 allocations an element | 3 |
| | | a-set-sink-builds-one-set | `(into #{} (map inc) v)` allocates per element what one transient set's `conj!` does | 4 |
| | | a-read-once-sink-is-never-built | `(count (into [] xf v))` 0 an element; `(mapv inc (filterv even? v))` = `sink-alone` of its outputs | 4 |
| `u5_map_entries_test.vs` | TS-U5.2 | a-map-source-mints-no-entry | destructured `[k x]`, `val`, a key filter and a step-less reduce with a `val`-reading F each allocate per entry what `reduce-kv` (the cursor alone) does | 5 |
| | | an-escaping-entry-is-a-map-entry | NEGATIVE: `(into [] (map identity) m)` answers MapEntries equal to `(seq m)`'s | 5 |
| `u5_early_exit_test.vs` | TS-U5.3 | early-exit-costs-what-it-reads | `take` (transducer and chain), `take-while`, `first` / `filter`, `some`, a literal rf's `reduced`, `iterate` + `take`: the answer, and the same allocation count over a 10^4 source as over 10^8 | 3 |
| | | a-literal-rf-stops-without-a-frame | the literal rf allocates no more than a pure scalar sum of the same 40 elements | 6 |
| `u5_legality_test.vs` | TS-U5.4 | an-impure-stage-keeps-the-chunked-order | NEGATIVE: a logging `map` under a logging rf over 40 vector elements logs Clojure's order: 32 `:m`, 32 `:f`, 8 `:m`, 8 `:f` | 2 |
| | | an-element-context-interleaves | `transduce` of the same stage logs `:m`, `:f` per element | 2 |
| | | a-threaded-chain-with-an-impure-stage-realizes-a-chunk | NEGATIVE: `(first (->> (range 1 100) (map counting) (filter odd?)))` runs the stage 32 times (Clojure's answer) | 2 |
| | | an-escaping-lazy-seq-stays-lazy | NEGATIVE: a returned `(map inc v)` is unrealized and its `first` realizes 32; a let-bound chain read twice answers both reads; an infinite source returns | 7 |
| | | fused-answers-equal-the-unfused | 16 pipelines × 7 inputs (vector, range, list, map, string, empty, one) equal their `no-fuse` twins | 1–7 |
| `u5_certificate_test.vs` | TS-U5.5 | the-ir-names-source-stages-and-sink | `pipeline-explain` over let-bound vector / range / map sources: `:cursor`, stage kinds, sink kind and prealloc, the laws applied | 1 (laws at 3–5) |
| | | any-source-dispatches | a defn parameter's source is `:dispatch`, prealloc `:if-counted` | 1 |
| | | impure-stages | a printing `map` under `reduce` is refused `:impure-stage`; under `transduce` it is fused by `:element-context` | 2 |
| | | reduced-is-a-tag-for-a-literal-rf | `:exit :tag` for a literal rf, `:frame` for a named one; `:law/reduced-tag` present | 6 |
| | | an-escaping-source-is-refused | `:refused :shared-source` | 7 |
| `u5_sources_test.vs` | TS-U5.3 | a-written-range-answers-its-unfused-twin | 19 sites over a `(range …)` written in the site (literal and bound parts, a step up, down and the wrong way, no end, an empty span, a non-int part, every sink, both sides of the engine's 4,095) equal their `no-fuse` twins | 3 |
| | | a-step-less-reduce-over-a-range-answers-its-unfused-twin | 7 step-less sites, `(reduce F INIT (range …))` for `+ - * max bit-xor`, a Double seed and the two-arity reduce, equal their twins | 3 |
| | | a-written-iterate-answers-its-unfused-twin | 8 sites over an `(iterate g x)` (a take transducer, a take chain, `take-while`, `first` / `filter`, `into`; `g` a keyword, a call, a local) equal their twins | 3 |
| | | g-runs-as-often-as-iterate-runs-it | `g`'s call count for 0, 1 and 3 elements read, and the order of `g`, a logging stage and a logging rf: JVM Clojure 1.12.0's values (§8, the JVM re-check) | 3 |
| | | a-written-source-builds-no-carrier | a step-less reduce over a range, a take chain and a take transducer over an iterate: the same allocation count over two source sizes | 3 |
| `u5_sources_certificate_test.vs` | TS-U5.5 | a-written-range-is-a-counter | `:cursor :range` and `:counted :static` for a bound end and for three Long literals; `:dispatch` for a three-argument range with a bound part; `(range)` not counted and never `:par`; a step-less reduce is a site with no stage | 1 and 3 |
| | | an-early-stop-is-not-split | `(first (filter …))`: `:ctx :first`, `:exit :frame`, no `:par`, `:law/sink-first` | 1 and 3 |
| | | a-written-iterate-is-a-loop-local | `:cursor :gen`, not counted, no `:par`; an iterate under a mapcat step is no site | 1 and 3 |
| | | the-walk-order-and-the-laws | a threaded two-arity reduce's laws in walk order; two sites in one form numbered 1, 2 | 1 |
| | | refusals-and-what-is-never-evaluated | `:unknown-step`, `:impure-stage` (the form's atom untouched), `:not-walked` inside a `deftest` | 1 |
| | | a-take-behind-a-stage-is-guarded-or-refused | a take transducer behind another stage: `:guard :positive` for a count read at run time, none for a literal above 0 or a take in front; `:refused :take-not-positive` for a literal 0, `:take-count` for a reduced eduction | 1 and 2 |
| `u5_take_count_test.vs` | TS-U5.4 | a-take-transducer-reads-one-element-whatever-its-count | `transduce`, `into`, a reduced eduction and the three-argument transduce with a counting stage in front of `(take n)`, n = 0, −1, 1, 2, 5, a literal 0, a call form, two takes, a filter in front, a written range and a written iterate: [value, calls] equal JVM Clojure 1.12.0's (§8, the JVM re-check) and the `no-fuse` twin's | 2 (§8) |
| | | a-take-in-front-and-a-lazy-take-read-nothing | a take in front of every stage, and the lazy `(take n coll)`: no element read for n ≤ 0 | 2 (§8) |

TS-U5.6 (the record line) is checked by unit 7's checker, not a VS test.

## 5. The measurements

The plan's rows, with their cited baselines (`PLAN.md` §8 row 5; `docs/transducers-from-the-ground-up.md` §0 item 3
and §4 Tables A–C, pair `e000a1ff8`, 2026-11-05): "9–14 µs and 1.2–2.1 KB per element" against the loop floor "1 ns,
zero-allocation". Current baselines: **unmeasured: phase 0 receipt** (§1.4).

The rows U5 must move, by name in the benches: Table A `transduce`, `into-xf`, `filterv-mapv`, `eduction`, `sequence`,
`thread-last`, `lazy-nested`, `vec-lazy`, `iterate-take-xf`; Table B `reduce-range`, `count-sequence`, `count-lazy`,
`transduce-fn`, `into-transient`; Table C `vec-lazy`, `vec-transduce`, `vec-into-xf`, `map-reduce-entries`,
`map-transduce-vals`, `map-lazy-vals`, `str-lazy-count`, the four early-exit rows. Rows U5 does not claim and must not
regress: `hold-head`, `vec-sequence-twice` (a chain read twice is `:shared`), `seq-walk`, `lz-nats-take-reduce`,
`iterate-take-lazy`, the two `juxt-*` rows, `transduce-user-xf`, `cat-xf` (a fn transducer is not a stage kind U5
reads; see open question 2).

The done bar, per row: allocated bytes per element = the `sink-alone` row's for the same outputs (0 for a scalar sink),
plus the stage fns' own; ns per element ≤ `loop` + `sink-alone`, both measured in the same run. Each row is read with
`VS_PIPE` unset and with `VS_PIPE=0`, so the receipt shows U5's own delta against F1's.

The commands (outputs to the scratch directory, never the tree — CLAUDE.md "No build outputs in the source tree"):

```
vs compile test/perf/pipelines/xf_bench.vs  -o "$SCRATCH/xf_bench.wasm"
vs compile test/perf/pipelines/xf_bench2.vs -o "$SCRATCH/xf_bench2.wasm"
vs compile test/perf/pipelines/xf_bench3.vs -o "$SCRATCH/xf_bench3.wasm"
wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/ "$SCRATCH/xf_bench.wasm"
VS_PIPE=0 vs compile test/perf/pipelines/xf_bench.vs -o "$SCRATCH/xf_bench_f1.wasm"   # and the other two
```

(the run line is the transducers doc's, §4; run each heavy job alone, in the background, with a log — CLAUDE.md "Heavy
jobs run alone"). The compile-time cost of the planner: the `t-edit` price row of `toolchain/prices.tsv` re-read on the
probe pair against the shipped pair, unmeasured: phase 0 receipt.

**Before and after are whole compiles with the switch named** (coordinator, 2026-12-11, verbatim: "For before/after
comparisons, use whole compiles with the switch named, and say so in the receipt."). The lines above are those: each
bench requires `vs.memstat`, so each `vs run` and `vs compile` of it is a whole compile, and the after line names
`VS_PIPE=0`. What the switch does not do yet is the coordinator's front defect (c) (the phase 0 receipt's §7): on the
shipped pair `VS_PAR=0` reached the compile in one run of five, and `vs compile` wrote byte-equal modules with and
without it; the switch is not in the compile key. It is not worked around here. So each A/B also compares its two
modules (`cmp "$SCRATCH/xf_bench.wasm" "$SCRATCH/xf_bench_f1.wasm"`), and the receipt reports a byte-equal pair as a
comparison that measured nothing, with that line.

### 5.1 Step 0, measured, and the expected delta per row

Measured Fri 2026-12-11, 5:49–6:14 PM ET, on the shipped pair of main `118cc688a50` (linux-x86_64, 4 cores); the
tables and the raw rows are `docs/receipts/2026-12-11-type-system-phase0/README.md` §7 and `u5-step0-rows.txt`. Every
"today" below is from that run, n = 10^6 unless noted. An expected delta is stated only with its basis: the bar of
this section (bytes: `sink-alone` of the same outputs, 0 an element for a scalar sink; time: ≤ `loop` + `sink-alone`)
applied to the measured row, or a hand shape — the loop the step emits, written by hand and measured in the same
receipt. Where neither exists the cell says so.

The bars measured: `loop` 0 ms / 3,104 B; `sink-alone` 182 ms / 68,151,984 B (500,000 outputs, 136 B an output);
`sink-alone-sized` 161 ms / 66,574,400 B; `sink-alone-transient` 186 ms / 68,152,560 B; `map-reduce-kv`, the map
cursor alone, 75 ms / 11,519,808 B at n = 10^5 (115 B an entry).

| row | today, ms / bytes | expected after its step | basis | step |
| --- | --- | --- | --- | --- |
| `iterate-take-lazy` | 19,937 / 2,459,799,072 | 0 B an element; the row's time at the loop's | hand shape `h-iter-xf-inplace`: 0 ms and 9 allocations a call at n = 10^6 | 3, in this change list |
| `iterate-take-xf` | 1,528 / 61,897,696 | the same loop | the same hand shape | 3, in this change list |
| `reduce-range` | 1,248 / 281,680 | 0 ms; the call's constant | hand shape `h-reduce-range`: 702 allocations and 1,673 ms as written, 9 and 0 ms as the counter loop | 3, in this change list |
| `transduce`, `eduction`, `sequence`, `thread-last`, `lazy-nested` | 1–2 / 5,664–5,952 | already 0 B an element; the call's constant falls | hand shape `h-sum`: 39 allocations a call as written, 9 as the counter loop | 3, in this change list |
| `take10-*`, `first-filter-*` (10^8 range) | 0 / 5,408–5,792 | unchanged in bytes an element; the same constant fall | hand shapes `h-take-xf`, `h-first`: 26–36 allocations a call as written, 7 and 12 by hand, the same over 10^4 and 10^8 | 3, in this change list |
| `into-xf` | 232 / 68,155,216 | ≤ 68,151,984 B (−3,232 B) and ≤ 182 ms (−50 ms); 0 B an element where the read-once rule takes the `count` around it | the bar; §2.6 | 4 |
| `into-transient` | 224 / 68,155,216 | ≤ 68,152,560 B (−2,656 B) and ≤ 186 ms (−38 ms) | the bar | 4 |
| `filterv-mapv` | 775 / 154,409,120 | ≤ 68,151,984 B (−86,257,136 B, −55.9 %) and ≤ 182 ms (−593 ms) | the bar; the inner vector must be owned (U3 `own-of`) | 4 |
| `vec-lazy` (xf_bench: `count` of `vec` of a chain) | 2,217 / 261,487,808 | ≤ 68,151,984 B (−193,335,824 B, −73.9 %) and ≤ 182 ms (−2,035 ms) | the bar | 4 |
| `reduce-eager-vec` | 824 / 148,242,896 | not named by §5's lists; 0 B an element if step 4's read-once rule covers a reduce over an owned `mapv` | no measurement of mine | 4, if claimed |
| `count-sequence` | 2,431 / 208,884,592 | 0 B an element (a scalar sink), the row at `count-lazy`'s 7 ms / 85,392 B | `count-lazy`, the same fold spelled as a chain, measured in the same run | 4 (the `count` sink over a `sequence` view; no type needed) |
| `transduce-fn` | 329 / 30,954,368 | 0 B an element, the row at `transduce`'s 1 ms / 5,664 B | `transduce`, the same fold with `+`, same run | 6 (a multi-arity literal rf inlined) |
| `vec-into-xf` | 896 / 68,156,304 | bytes already under `sink-alone`'s; ≤ 393 ms (`vec-sink-alone`, −503 ms) | the bar; `xf` is a var, so the site needs U1's type of `(comp (map f) …)` | 4, with U1 |
| `vec-lazy` (xf_bench3), `vec-transduce`, `vec-reduce-plain` | 12–17 / 79,856–286,480 | already 0 B an element | — | — |
| `map-reduce-entries` (10^5) | 208 / 127,340,480 | ≤ 11,519,808 B (−115,820,672 B, −91.0 %), ≤ 75 ms | the bar: `map-reduce-kv` | 5 |
| `map-transduce-vals` (10^5) | 1,167 / 625,129,120 | ≤ 11,519,808 B (−613,609,312 B, −98.2 %), ≤ 75 ms | the same | 5 |
| `map-lazy-vals` (10^5) | 1,090 / 625,119,264 | ≤ 11,519,808 B (−613,599,456 B, −98.2 %), ≤ 75 ms | the same | 5 |
| `str-lazy-count` (10^5) | 171 / 15,047,216 | 0 B an element beyond the string cursor's own | unknown until a string-cursor floor row exists: none is in the benches | 3, with U1 |
| `str-transduce-count` (10^5) | 268 / 19,774,464 | not claimed: its rf is a `completing` call, not a literal or a known reducer | — | — |
| `hold-head`, `vec-sequence-twice` | 3,736 / 352,333,056 · 2,343 / 162,805,664 | 0: a chain read twice is `:shared` and stays the library's | §5 | — |
| `thread-last-nofuse` | 3,490 / 336,336,320 | 0: the author wrote `no-fuse` | — | — |
| `seq-walk`, `lz-nats-take-reduce`, `cat-xf`, `transduce-user-xf`, `partition-all-*`, `juxt-*` | see the receipt | 0: not sites U5 reads (§5; open question 2) | — | — |

Two rows move that §5 above lists as not claimed or not at all. `iterate-take-lazy` is a chain read by one `reduce` in
the same form over an `(iterate f x)` written in the site, which step 3 names; it was the largest row of the
receipt's gap table. `reduce-range` was listed as claimed and is a step-less reduce, which F1 left to core's `reduce`.

**The red tests, and what steps 1 and 3 of this change list are expected to turn on the probe pair** (before any unit
5 code: `VS-TEST: files=5 pass=0 fail=4 walled=1`, the receipt's §7). None of this is run until the probe pair exists:
the analyzer cannot be driven from a program (§3), so each line is a reading of the code against the test.

| file | before | expected on a probe pair of steps 1 and 3 alone |
| --- | --- | --- |
| `u5_certificate_test.vs` | walled: `Unable to resolve symbol: pipeline-explain` | compiles. `impure-stages` green; `the-ir-names…` green for the range site, red for `:cursor :vec`, `:map-kv`, `:law/owned-sink`, `:law/prealloc`, `:law/entry-elide` (U1, steps 4 and 5); `any-source-dispatches` red on `:prealloc :if-counted` (step 4); the last two deftests red (steps 6 and 7) |
| `u5_early_exit_test.vs` | 8 passed, 8 failed | `early-exit-costs-what-it-reads` green (every site is a range or an iterate written in the site); `a-literal-rf-stops-without-a-frame` red (step 6) |
| `u5_sink_only_test.vs` | 18 passed, 11 failed | unchanged: every source is a defn parameter, so its cursor is `:dispatch` until U1 |
| `u5_map_entries_test.vs` | 8 passed, 4 failed | unchanged (step 5) |
| `u5_legality_test.vs` | 119 passed, 2 failed | unchanged (steps 2 and 7); `fused-answers-equal-the-unfused` must stay green over its range inputs |
| `u5_sources_test.vs` (added with step 3) | 222 passed, 2 failed: `a-written-source-builds-no-carrier` for the step-less reduce (757 allocations for 1,000 elements, 704 for 3,000,000) and the take chain over an iterate (214 for 5, 1,788 for 50); the take transducer over an iterate already allocates 52 for both, and every answer, `g`'s call counts and the order already equal Clojure's | green: the two cost rows turn, the 222 hold |
| `u5_sources_certificate_test.vs` (added with steps 1 and 3) | walled: `Unable to resolve symbol: pipeline-explain` | green |
| `u5_take_count_test.vs` (added with the take fix, §8) | 23 passed, 16 failed: every fused site with a count of 0 or less behind a stage answers 0 calls for Clojure's 1 (the iterate rows pass today: the plain-source gate refuses them) | green |

## 6. Dependencies

- **Unit 1** (types): `ty-of` at a walk position, per §2.1 and §2.4; the type of `(map f)` carrying `f`'s identity; the
  record channel for summary lines (U5's `pipeline` line rides it). Without U1 every source is `:dispatch` and U5 is
  F1 with U3's gate.
- **Unit 3** (effects, ownership): `row-of` per stage fn (from its record summary for a named callee), `own-of` for the
  source and the sink's target, `param-use` for entry elision. The legality rule (§2.5) and every sink rule (§2.6) are
  read from these.
- **Unit 2** (unboxing), soft: the element and accumulator locals. PLAN §5 relies on it ("Element values stay in wasm
  locals with their own types (L1 unboxing)") though §8 lists no dependency of unit 5 on unit 2; until it lands the
  rung keeps F1's numeric accumulator unboxed as today.
- **Unit 4** (capabilities): a capability label in a stage row is not silent, so rule 2 refuses it; nothing else crosses.
- **Unit 6** consumes the law table of §2.8: one theorem per law, over VsM, with the premises as hypotheses, plus the
  cost statement of §2.6.
- **Unit 7** consumes the `pipeline` record lines: it replays `:laws` in order and re-checks each premise against the
  record summaries (the rows, the ownership facts) of the definitions the site names.
- **Unit 8** retires F1's purity gate, `auto>>`'s head-name grouping, zh-sp's consumed-once chains and THE COUNTED
  RANGE's doseq arm once U5's typed rules cover them; U5 retires nothing.

## 7. Open questions, each with a recommendation

1. **Escaping lazy chains as one view.** PLAN §5: "A lazy seq that escapes stays lazy, as a cached view over a cursor
   and a transducer run." Rewriting an escaping `(map f (filter p xs))` into `(sequence (comp …) xs)` changes what is
   realized when: the view buffers 32 outputs, the lazy HOFs 32 source items (`pkt_a4_lazy_test.vs:52-61`), and
   `realized?` of a fresh `(map inc v)` is false in Clojure. Recommend: U5 leaves an escaping chain exactly as written
   (step 7), and the view rewrite of pure escaping chains is taken only when it keeps every count of
   `pkt_a4_lazy_test.vs:52-81` — a later unit, not this one.
2. **Fn transducers as stages.** `(comp (map f) cat)` and a user `(fn [rf] …)` are not stage kinds (Table C `cat-xf`,
   Table B `transduce-user-xf`). Recommend: `cat` read as `mapcat identity` (kind 7, as the transducers doc §5.1
   proposes) in step 3; a user transducer stays the library's, its row unchanged.
3. **The inlined map cursor's block.** Recommend a value form with its own typekey and a tally row (as RDCD), freed by
   the scope like any temporary, in one kernel landing (step 9); never a per-thread scratch held across user code
   (rule 12's (b) and (d) fail when a stage throws).
4. **A sink whose target is a parameter.** `(into acc xf xs)` with `acc` a parameter is `:shared` at the generic entry.
   Recommend: refused at the generic entry; an instance specialized for an owned argument (PLAN §4.1 "Specialization,
   keyed by definition") takes the owned sink.
5. **The two-arity `reduce` over an empty chain** calls F with no arguments (F1's `f1-reduce2`, :8440-8443). Keep it
   as F1 writes it; `:law/reduce2` names it.

## 8. As built: steps 0, 1 and the type-free part of step 3 (2026-12-11, branch `ts/unit-5`); steps 2, 4, 5a, 6, 7 and 8 written, unbuilt

What is written, where it differs from §2 and §3, and what stays unverified. Nothing in `analyzer.vs` or `macros.vs`
below has run: a change to either reaches a compiler only through the probe pair (§3). What was checked without one,
on the shipped pair of main `118cc688a50`: both files compile, every form (`scripts/corpus-emit macros.vs`, 6:27 PM
ET, 227 s: 638 of 649 forms emitted, rc 0, no trip, no gap; `scripts/corpus-emit analyzer.vs`, 6:32 PM ET, 259 s:
1,646 of 1,707; the forms with no row are each file's `declare`s, 11 and 61, which is why the tool's own verdict line
reads `DIED … rc 0 with N forms unreported`), and tier 1 is green (`scripts/check-tier1`, 21 checks). With the take
fix below (commit `2d082d9e1`), the same two checks again: `scripts/corpus-emit macros.vs`, 7:01 PM ET, 201 s, 641 of
652 forms emitted; `scripts/corpus-emit analyzer.vs`, 7:05 PM ET, 256 s, 1,648 of 1,709; each rc 0, no trip, no gap,
the forms without a row the same 11 and 61 `declare`s; tier 1 green in that commit's hook. The loops the
emitter writes were measured as hand shapes (§5.1); the tests they should turn are the second table of §5.1.

**Step 0.** The rows `sink-alone`, `sink-alone-sized` (`xf_bench.vs`), `sink-alone-transient` (`xf_bench2.vs`),
`vec-loop`, `vec-sink-alone`, `vec-sink-alone-sized` (`xf_bench3.vs`); the measurement and the expected delta per row
are §5.1 and the receipt's §7.

**Step 1, the description and `pipeline-explain`.**

- `(pipeline-explain FORM)` is answered by the walk (`analyzer.vs` `pl-explain`, the first arm of `f1-walk`): FORM is
  walked in explain mode, where a site is recorded (`pl-note!`, `pl-ir`) instead of lowered and a candidate a gate
  refused is recorded with the gate's note (`pl-off!`, `pl-note-off!`). The builtin macro of the same name
  (`macros.vs` `expand-pipeline-explain`) is what an unwalked form answers: `[{:vs/pipeline 1 :refused :not-walked}]`.
- **The description says what is emitted at this commit, not what the unit will emit.** So until their steps land:
  `:sink :prealloc` is `:none` (step 4 sizes the builder; `any-source-dispatches` asserts `:if-counted`), no
  `:law/owned-sink` / `:law/prealloc`, `:exit` is `:frame` for every reducing fn that is not a never-reduced core
  reducer (step 6's `:tag`), no `:shared-source` refusal (step 7), `:cursor` is `:range`, `:gen` or `:dispatch` only
  (`:vec`, `:map-kv` need U1's type of a local), and there is no `:source :type` or stage `:row` (U1, U3).
- Keys beyond §2.2: `:legal :by` names the verdict that stood in for the effect row (`:f1-purity`, or `:context` for
  an element context); `:par true` marks a site PAR lowers to its run-time choice between this pipeline and the
  ordered engine; a sink the walk does not know is `:kind :rf` with the fn under `:rf` (the two-arity reduce's `:init`
  is `:first-element`); a `take` / `take-nth` stage carries its bound under `:n`. `:site` numbers the sites of the
  explained form from 1 in walk order. F6's producer, where it accepts a site F1 offers it, is not reported.
- Refusals recorded: `:impure-stage` with `:stage` (counted in the order an element meets the stages),
  `:unknown-step`, `:shadowed-head`, `:not-walked`, and the two of "A defect found" below. A plain
  `(into [] CHAIN)` is a chunked context although the site it becomes is a transduce.
- Names: §2.3's `pl-plan` is `pl-ir` + `pl-note!`; `pl-cursor` takes `[x ks locals ns]` (the walk's locals and
  namespace are the environment it has until U1's table; `ks` because an iterate under a `mapcat` step is `dispatch`).
  The section sits in two parts, each above its first user (the corpus defines before use): the switch, the explain
  state and the cursor after `f1-why-mode`; the description above `f1-walk`. `VS_PIPE=0` turns the planner off: every
  site is lowered as F1 lowers it and `pipeline-explain` answers `:not-walked`.

**Step 3, the sources that need no type table.**

- The spec vector grows by four past F1's ten only for a known cursor: `[10]` the cursor (`"range"` / `"gen"`), `[11]`
  the sink (`false` until step 4), `[12]` the exit (`"none"` / `"frame"`), `[13]` the cursor's parts. A `dispatch` site
  hands the emitter F1's ten elements, so its bytes are unchanged.
- **`(range)`, `(range E)`, `(range A E)`** written in the site: one counter loop, no door chain, no carrier
  (`macros.vs` `-f1-armr`). A part that is a Long literal stands in place; any other part is bound once where X was
  (A before E) and tested at run time: the counter loop runs when each bound part is an int, spelled `(long …)` so the
  counter stays unboxed; any other value (a Double, a BigInt, not a number) takes the seq walk over
  `(clojure.core/range a e)` built from the values already evaluated — today's elements and today's exceptions.
  **`(range A E S)`** only when A, E and S are Long literals within ±10^9 and S is not 0; any other three-argument
  range is `dispatch`.
- **`(iterate g x)`** written in the site, with no `mapcat` step: one loop whose element is a local (`-f1-armg`); the
  next element is `(g x)` computed when the loop reads it, under the take guard, so `g` runs exactly as often and in
  the same order against the stage fns and the reducing fn as Clojure's `Iterate` runs it (n elements read are n − 1
  calls). A chain with a `take` / `take-while` step over a written iterate is now a site (F1's plain-source gate
  refused it).
- **A step-less `(reduce F INIT (range …))`** with F one of core's never-reduced numeric reducers is a site (the
  counter loop with F in it). Unverified until the probe pair: whether C9, which runs before F1, takes the form first.
- **PAR.** Three sites the ordered engine no longer takes while the planner is on: a reducing fn literal that mentions
  `reduced` (the walk's own `first` / `some` sinks included — the engine runs the whole chain over a slice before F
  sees its first output, §2.7), a written iterate, and a bare `(range)`. For a written `(range E)` / `(range A E)` seed
  the parts are bound instead of the carrier; the sequential arm is the counter loop, and the carrier is built only on
  the way into the engine, behind the same three questions as before (not a worker, more than one processor, more
  than MIN elements).
  - **The first of the three is a policy, and it is open until it is measured.** Operator, 2026-12-11, verbatim: "The
    changed parallel policy (a reducing fn that uses `reduced` is no longer handed to the parallel engine) must be
    measured on their pair, not argued." The other two change no run: an iterate and a bare `(range)` are not counted
    seeds, and the engine's go test passes only for a vector or a line view (`vs.core/prog-h-fold-counted?`).
  - **The instrument** is `test/perf/pipelines/par_stop_bench.vs`, one run and no switch:
    `bin/vs run --max-threads 4 test/perf/pipelines/par_stop_bench.vs`. Each early-stop site is read three ways in
    one compile. As written, over a vector: the policy's site. With the same reducing fn handed in by name
    (`-split`): the policy reads the site's text (`pl-stops-early?`: F a fn literal that mentions `reduced`), does
    not see it, and the engine takes the site as PAR did before. And the as-written site over a list of the same
    elements (`-one`): the engine's own run-time test sends it down the site's one-thread arm. Stops are at the
    first element, the middle and never (k = 0, n/2, n); `sum-all` is the control.
    Its stage builds 400 short strings an element and no row laps `vs.memstat`: the first version's 2,000 steps of
    boxed arithmetic kept four cores busy and gained nothing from them, and arming the tracking took part of the
    split's gain (the bench's header and the receipt's §7 have both measurements).
  - **On the probe pair** a row and its `-split` twin differ by the policy and by nothing else, and the `-one` row
    says what the plain row should read.
  - **It can be read before the probe pair is built.** On a pair without unit 5 the plain and `-split` rows are both
    the split and the `-one` row is the loop the policy would run instead. So the frozen change list can hold the
    policy the measurement chose.
  - **No switch, because a switch is not read here.** On the shipped pair `VS_PAR=0` was read by one run in five:
    not on a second `vs run` of a file, not by a whole compile, not by `vs compile` (byte-equal modules). The
    receipt's §7 has the six rows. `VS_PIPE=0` is read the same way; §5 has what that means for its A/B.
  - **A stop does not stop the workers.** The engine walks its slices' futures lazily and cancels none
    (`vs.core/prog-h-fold-site`), so a split site that stops early answers while slices it no longer needs are still
    running. MEASURED with the first version's stage (the receipt's §7, n = 8,000): a one-thread row placed right
    after such a row read 6,025–8,014 ms for 4,001 elements where 8,000 elements read 7,664–8,105 ms. The time a split
    row answers in does not hold that cost. So the bench runs its `-one` rows first and a full pass (`settle`) after
    every vector row that can stop early.
  - **This box's rows** (the shipped pair of main `118cc688a50`, 4 cores, 2026-12-11 8:32–8:34 PM ET; the
    receipt's §7 has every row and n = 2,000), n = 8,000, ms:

    | site | k | as written, vector: ms | `-split`, F by name: ms | `-one`, list seed: ms |
    | --- | ---: | ---: | ---: | ---: |
    | `sum-all` (control) | – | 2,093 | – | 2,546 |
    | `stop-at` | 0 | 547 | 601 | 0 |
    | `stop-at` | 4,000 | 1,689 | 1,590 | 1,268 |
    | `stop-at` | 8,000 | 2,484 | 2,372 | 2,458 |
    | `first-at` | 0 | 572 | 457 | 0 |
    | `first-at` | 4,000 | 1,249 | 1,296 | 1,231 |
    | `first-at` | 8,000 | 1,802 | 2,212 | 2,429 |
    | `some-at` | 0 | 566 | 433 | 0 |
    | `some-at` | 4,000 | 1,637 | 1,532 | 1,224 |
    | `some-at` | 8,000 | 2,054 | 2,098 | 2,463 |

    On this pair the as-written and `-split` rows are both the split, and they read alike at every k. A stop at the
    first element answers in 433–601 ms split and 0 ms on one thread; a stop in the middle, 1,249–1,689 ms split and
    1,224–1,268 ms on one thread; a site that never stops, 1,802–2,484 ms split and 2,429–2,463 ms on one thread. The
    control, `sum-all`, read 2,093 ms split against 2,546 ms on one thread, and the twelve `settle` passes, the same
    full pass split, 1,765–2,722 ms; every split row ran with 3.4 to 4.0 cores busy. So here a split full pass takes
    from 7 % more to 31 % less time than one thread, for four cores. The policy gives that up on a site that never
    stops (here from 1 % more to 26 % less), and it takes back what the split spends on a stop: from 1 % to 34 % more
    at the middle, and 433–601 ms where one thread needs none at the first element. At n = 2,000 the shape is the same
    (the receipt's §7). These are one box's rows on a pair without unit 5: what to expect, not the verdict.
  - **To take the policy out**: drop the first test of `pl-par-refuses?` (`analyzer.vs`); with it goes one assertion,
    `u5_sources_certificate_test.vs` an-early-stop-is-not-split's `(nil? (:par s))`. A reducing fn passed by name is
    split under either choice: seeing a stop through a name takes unit 3's summary.
- Not done in this change list, though no type is needed: `(count (sequence xf xs))` as a sink (row
  `count-sequence`), a multi-arity literal reducing fn inlined (row `transduce-fn`), `cat` read as `mapcat identity`
  (open question 2), a take bound that is a call written unboxed (the receipt's §7, last paragraph) — and a take
  bound that is a number LITERAL, which the emitter also binds to a let temp (`auto-walk-fold`'s `views` loop takes
  every slot that is not a symbol, a keyword or a beta-reducible fn): by the same reading it boxes the counter each
  step. Not measured: the rows that hold a literal take read 5 to 400 elements.

**A defect found and fixed in this change list: the take transducer whose count is not positive (§2.5 rule 1).**

- Clojure's `(take n)` transducer reads one element whatever n is: a count of 0 or less passes nothing on and stops at
  the first element that reaches it, so every stage in front of it has run on that element. The lazy `(take n coll)`
  reads nothing. F1's take is a counter the loop's head tests before it reads — the lazy reading, used for both.
- MEASURED (shipped pair of main `118cc688a50`, 4 cores, 2026-12-11 6:52 PM ET; `c` counts the map stage's calls;
  the receipt's §7 has the rows): `(transduce (comp (map (fn [x] (swap! c inc) x)) (take n)) + 0 [1 2 3])` answered
  `[0 0]` for n = 0 and n = −1, and for a literal 0; `(into [] (comp … (take 0)) v)` `[[] 0]`. Under `no-fuse` each
  answers `[0 1]` / `[[] 1]`, Clojure's. n = 2 answers `[3 2]` both ways. The fused loop is otherwise exact: an
  element context needs no gate only because the loop IS the transducer's order, and here it was not.
- The fix, by the take's count, for a take BEHIND another stage (a take in front of every stage runs nothing in
  Clojure either):
  - a number literal above 0: the loop, unchanged;
  - a number literal of 0 or less: no site, the form runs as written (`analyzer.vs` `pl-take-never` in `f1-site0`'s
    transduce arm; `:refused :take-not-positive`);
  - any other form, in a transduce-mode site (`transduce`, and the `into` F1 reads as one): the loop behind one test
    a call, `(if (number? n) (< 0 n) true)`; when it fails the call is `clojure.core/transduce` over the parts the
    site has already evaluated, in Clojure's order — the same steps, F, INIT and the source (`macros.vs`
    `-f1-take-test`, `-f1-lib`). Nothing is asked an element, and the loop's bytes are today's. The description says
    `:guard :positive` on the stage;
  - any count that is not a literal above 0, in a reduced eduction: no site (`pl-take-open` in `f1-view-site`;
    `:refused :take-count`). That site is the reduce mode's, which the emitter cannot tell from a lazy chain's, so it
    carries no test; the library's reduce of the eduction is exact. A `sequence` view's stages passed the purity
    gate, so no call is there to count.
- Left as it is, named: a stage in front of such a take that THROWS on the first element throws in Clojure and not in
  a fused `(reduce F INIT (sequence XF X))` or a lazy chain C9 or F1 reads as pure — the lazy chain is right (it reads
  nothing), the sequence view is not, and telling them apart needs unit 3's `:throw` row (§2.5 rule 3).
- Pinned by `u5_take_count_test.vs` and `u5_sources_certificate_test.vs` a-take-behind-a-stage-is-guarded-or-refused.

**The JVM re-check of the expected values.** Operator, 2026-12-11, verbatim: "The expected values came from Babashka,
not the JVM. Clojure on the JVM is the reference, so they re-check those rows with the JVM before the tests move to
green."

- The rows are every assertion of `u5_take_count_test.vs` (39) and the 6 of `u5_sources_test.vs`
  g-runs-as-often-as-iterate-runs-it: the ones that hold a written expected value. Everything else in the unit's
  tests compares a site with its `no-fuse` twin or counts allocations, which no Clojure answers.
- Both files run as they are on JVM Clojure with `no-fuse` defined as the identity; the command is one line, in the
  phase 0 receipt's §7 (each file's header points there).
- MEASURED on this branch, 2026-12-11 7:47 PM ET: Clojure 1.12.0 on Java 21.0.13.1 (the Clojure CLI's bundled jar,
  no download), `Ran 7 tests containing 263 assertions. 0 failures, 0 errors.` Babashka 1.13.231 had printed the same
  values at 7:04 PM ET; no row differs between the two.
- That run is the branch's own. The gate on moving `test/xfail/type-system/u5/u5_take_count_test.vs` and
  `u5_sources_test.vs` to green is the coordinator's run of the same command, on the tree being landed.

**Step 6, reduced as a tag (§2.7): written 2026-12-11, unbuilt.** Coordinator, 2026-12-11, verbatim: "do NOT harvest
analyzer.vs or build a probe pair from it yet: on that pair a whole-file harvest of analyzer.vs runs the slab out" and
"Meanwhile, write steps 2 and 4–8 against U1 §6's ty- names exactly as §6 spells them, unbuilt." So nothing below has
compiled; its brackets balance, and that is all that was checked.

- One question, asked by both halves: `analyzer.vs` `pl-exit` answers `"none"` (F never answers reduced, `pl-nored?`),
  `"tag"` (`vs.macros/f1-tag?` holds, the planner on) or `"frame"`. `f1-emit` writes it as the spec's `[12]`;
  `pl-ir`'s `:exit` is the same answer; `pl-laws` adds `:law/reduced-tag` where the exit is `"tag"` and F names
  `reduced` (a literal with no reduced call is a `"tag"` exit by its untested tails alone, and no `(reduced e)` was
  rewritten).
- `f1-tag?` (`macros.vs`, THE REDUCED TAG, above B3): F is a fn literal of two params BETA inlines (`-f1-beta`), and
  every tail of its body, walked through `if`, `if-not`, `when`, `when-not`, `cond`, `let` and `do`, is one of
  `(reduced e)` with `e` free of reduced, or a form free of reduced; a reduced anywhere else (a test, a binding's
  init, an argument, a nested fn) answers no, and F keeps the one frame test after the call. The tails are written:
  `(reduced e)` → `e`, the loop's value (the frame path's `(unreduced a)` sits at the same tail of the same loop, so
  a transduce's completion and the two-arity reduce's first-element flag see what they saw); a value no reduced can
  be — `nil`, a number, a keyword, a vector or map literal, a call of core's numeric, comparing or constructing fns
  that no binding of F shadows — → the recur, untested; any other value → the frame test at that tail alone. A
  binding F destructures may shadow any name, so under one no call is called plain.
- The emitter reads `"tag"` only past the thirteenth element: a `"dispatch"` site whose exit is `"tag"` gets the
  fourteen-element spec (cursor `"dispatch"`, sink false, parts false); every other `"dispatch"` site keeps F1's ten,
  so its bytes are what they were. `auto-walk-fold` marks F's beta flag `"tag"` in the site's context, which
  `-f1-body`'s last arm reads; arm 1's helper keeps the frame test (its walk is F1's).
- A known gap of the description, not of the emission: `f1-emit` asks about the WALKED F and `pl-ir` about F as
  written. They differ only where F holds a site of its own, whose loop has a recur, so `-f1-beta` refuses the walked
  F and the emission is `"frame"` while the description says `:tag`.
- Should turn, on the probe pair: `u5_certificate_test.vs` reduced-is-a-tag-for-a-literal-rf (`:exit :tag` and the
  law for `c-tag`, `:frame` and no law for `c-frame`, whose F is a named defn), and the `e-reduced` row of
  `u5_early_exit_test.vs` (the stop builds nothing). Not yet measured: whether the untested recur moves the
  allocation rows of a literal F with no reduced call.

**Step 2, legality from effect rows (§2.5): written 2026-12-11, unbuilt** (the same instruction as step 6's). It calls
unit 3's `row-of`. That has been on this branch since ts/unit-3 `a6bd5c1aa` was merged, 2026-12-11 11:05 PM ET, on
the coordinator's ruling, without waiting for unit 3's landing. `row-of` is defined at analyzer.vs 9681, before F1's
gates (`f1-step-pure?` is at 10011), and its caller is at 10045, so no `declare` is written.

- THE STAGE ROWS (`analyzer.vs`, after `f1-step-pure?`): `pl-legal [kinds gs F locals ns]` answers `[rule nil nil]`
  or `[nil i row]`: rule 2 (`"silent-stages"`, every stage's row within `#{:alloc}`), rule 3
  (`"throwing-stages-silent-rf"`, every stage within `#{:alloc :throw}` and F within `#{:alloc :read-cell}`), else
  the refused stage — the first, in the order an element meets them, outside `#{:alloc :throw}`, else the first that
  throws. A stage fn is asked as `row-of` asks a fn literal (the row of calling it); any other form `g` as
  `(fn [pl__e0] (g pl__e0))`, so a named fn's row is its summary's, a local's is `:any`, and a form that builds the
  fn counts its own effects. A take / take-nth count is not asked. The env is `{:locals <F1's locals> :ns <nsc>
  :classes nil}`: no binding class is known at the walk, so every local is `:shared` to unit 3.
- The three chunked gates ask it under the planner, in place of `f1-step-pure?`: `f1-site0`'s lazy reduce chain,
  `f1-view-site`'s `sequence`, and `f1-into2` (F nil: the sink is the transient the site makes). Under `VS_PIPE=0`
  each is F1's purity, as before. PAR's judgment and C9's reader keep `f1-step-pure?`: they are not this step's.
- The description: each fn stage carries `:row`; a chunked site's `:legal` says the rows' rule, `:by :rows` (was
  `:f1-purity`); a refusal `:impure-stage` carries `:stage i :row`. A row is written as a vector form of its keywords
  in unit 3's label order, not a set: the reader host builds no set form. `:rule :no-rule` would mean the gate and
  the description disagree, a planner defect.
- Rule 5, the threaded chain: `vs.macros` `expand-auto-thread-last` asks `-auto-chain-ok?` before it groups a `->>`
  chain's transducible steps into `(sequence (comp …))`; the analyzer passes the predicate (`pl-chain-silent?`) for
  the length of the whole-program hook's analysis of one form (`auto-walk-analyze`) and clears it after. One step
  whose row is not silent leaves the whole chain threaded as written: a group upstream of it changes the chunks it is
  handed (a lazy `filter` hands on a chunk's survivors, `sequence` 32 outputs), a group downstream changes how far it
  is pulled. Rule 3 is not asked there: a threaded chain has no F. No predicate — `VS_PIPE=0`, or an `auto>>` written
  by hand — groups as before; `x>>`, `=>>` and `auto>` are not asked. The hook's form is top level, so the predicate
  runs with no locals: a stage that reads one asks unit 3 of a symbol it cannot place.
- Left as it is, named: a consumer in the chain that is not a transducible step (a fn of the whole seq) is handed
  `sequence`'s chunks where the lazy chain handed it the source's, and nothing here reads it.
- Should turn, on the probe pair (with unit 3): `u5_legality_test.vs` a-threaded-chain-with-an-impure-stage-realizes-
  a-chunk (the `->>` chain stays lazy, and its map runs for one chunk of 32 source items), and keep
  an-impure-stage-keeps-the-chunked-order, an-element-context-interleaves; `u5_certificate_test.vs` impure-stages.
  - Corrected 2026-12-12 (ET), from a measurement: the "keep" of an-impure-stage-keeps-the-chunked-order was never
    measured, and it is wrong. The shipped main pair 95a011ef answers it red, with `([:m 0] [:f 0] [:m 1] [:f 1])`
    (probe s8), as does the variant pair 82ff6974. Clojure logs 32 `:m` first. So it is a red this unit fixes, not a
    keep. The no-fuse twin keeps the chunked order (s12: `([:m 0] [:m 1] [:m 2] [:m 3])`). The variant's
    `pipeline-explain` refuses the site (`:impure-stage :stage 0.0 :row [:alloc :write-cell]`, s3), so a pass other
    than F1 interleaves it; its producer is graded below.

**Step 4, the sinks (§2.6): written 2026-12-11, unbuilt** (the same instruction as step 6's).

- What VS's into already is, read in `core.vs`: `(transient [])` is `(prog-h-cat (rt-accnew) [])`, an `rt-acc`
  builder (`prog--transient--1`, 14618), and `persistent!` of one is `rt-accvec` and the builder marked spent
  (`prog--persistent!--1`, 14633). So F1's `(persistent! (transduce XF conj! (transient []) X))` already has one
  builder; what it adds is a `conj!` call and a reduced test an output, the completion's `(conj! r)`, and no size.
- THE OWNED TARGET (`analyzer.vs`, above `f1-into-form`): an empty literal with no metadata is the site's own; `[]`
  as before, and under the planner `#{}` and `{}` too, in `f1-into-form` and `f1-into2` alike (into/3 is the same
  transduce over `(transient T)` for them).
- THE SINK the emitter writes (`pl-sink-kind`, the spec's `[11]`): `"vector-sized"` when every stage keeps the count
  (map, map-indexed, or none), `"vector"`, `"set"`, `"map"`, else false. `vs.macros` `auto-walk-fold` and `-f1-body`
  (THE OWNED SINK): a vector sink pushes each output with `vs.core/rt-accpush`; a set or map sink keeps F (the
  transient's `conj!`); neither tests for reduced, and the completion is not called. A vector sink's INIT is the
  builder itself — `(vs.core/rt-accnew)`, or, sized at a dispatch site, bound after the source:
  `(if (counted? s) (vs.core/rt-acc-sized (count s)) (vs.core/rt-accnew))`. A range or iterate cursor's sized sink is
  unsized (no `s` is bound there). The into's own `persistent!` around the site seals the builder once.
- THE SOURCE'S TYPE: the description's `:prealloc :source-count` (else `:if-counted`) reads `(ty-summary "ns/name")`
  for a source that is a var of this namespace with no local of its name (unit 1 §2.3, through `ty-read`'s head);
  the emission is the run-time `counted?` test either way. A local's type is not read: the walk runs before unit 1
  infers the root it walks, so that root's frame facts (`ty-slot-types`) are not there yet and the last root's are
  another form's (unit 1 §7 Q4). So `u5_certificate_test.vs` c-vec's `:cursor :vec` and c-vec-map's
  `:prealloc :source-count` (both read a let-bound local) stay red until that ordering is settled; the allocation
  rows do not depend on it.
  - `ty-summary` is unit 1's. Its contract has been on this branch since ts/unit-1 `66bb369b9` was merged,
    2026-12-11 11:27 PM ET, on the coordinator's 11:40 note. It is defined at analyzer.vs 28749, after the `declare`
    at 10832, so the declare publishes nothing over it.
  - It answers nil for every name until unit 1's step 4 fills `ty-env`. nil reads as no type, so the run-time
    `counted?` test decides.
  - Only the description calls it (`pl-ir`). Since step 8 that includes every real compile, not only explain mode.
    The emission calls no unit 1 function.
- THE SINK READ ONCE (`pl-sink-source`, in F1's reader chain before `f1-sink`): `(count (into [] XF X))` is read as
  `(reduce (fn [a x] (inc a)) 0 (eduction XF X))`; a nest of `mapv` / `filterv` over one collection as one
  `(into [] (comp …) X)`, only when both fns are silent (rule 2: the nest runs the inner fn over every element before
  the outer sees one) and each is a symbol, a keyword or a fn literal. `:law/sink-source` with premise
  `[:owned :inner]`.
- The description: an into sink names its target (`:kind :vector` / `:set` / `:map`), `:init` the target literal,
  `:owned true`, `:prealloc` as above; laws `:law/owned-sink` (premise `[:owned :sink]`) and, sized,
  `:law/prealloc`.
- Should turn, on the probe pair: `u5_sink_only_test.vs` the-vector-sink-is-the-only-allocation,
  a-set-sink-builds-one-set, a-read-once-sink-is-never-built; and `u5_certificate_test.vs` any-source-dispatches
  (`:if-counted`).

**Step 5a, the map read in place (§2.10): written 2026-12-11 (ET), unbuilt** (the same instruction as step 6's). No kernel
change: the arm calls `vs.core/rt-map-reduce-kv` in mode 0 (program_runtime.vs 94382), which mints no MapEntry.

- THE MAP READ IN PLACE, the analyzer's half (`analyzer.vs`, above `f1-emit`): `pl-kv?` marks a site when, under the
  planner, its cursor is "dispatch", it is not the two-arity reduce, every stage is map, keep, filter, remove or
  take-while, core's `key` `val` `first` `second` `nth` are core's at the site, and every fn that reads the element
  while it is still an entry (`pl-kv-readers`: the stages up to and including the first map or keep, else every
  stage and F) is core's `key` / `val` / `first` / `second`, or a fn literal whose entry parameter unit 3's
  `param-use` answers `:borrowed-read` (F only as a literal). The mark is the spec's `[14]`, and a dispatch site
  that has it takes the long spec.
- THE STEP-LESS MAP READ (`pl-stepless-kv?`, in `f1-site0`'s step-less branch): `(reduce F INIT m)`, F a
  two-parameter literal that reads its element `:borrowed-read`, is a site under the planner. `f1-emit` marks it
  `"lib"` unless C9 or the range counter admitted it, and its other branch is core's `(reduce F INIT s)`, with no
  arm 1, so a source that is not a plain hash map is reduced as it was.
- The emitter's half (`vs.macros`, THE MAP READ IN PLACE, above B3; `auto-walk-fold`): one more arm at the head of the
  door chain, `(if (vs.core/prog-h-kv-map? s) (vs.core/rt-map-reduce-kv (fn [acc k v] BODY) INIT s 0) …)`. In BODY,
  `key` / `first` read k, `val` / `second` read v, `(fn [[a b]] …)` becomes `(let [a k b v] …)`, and `(fn [e] …)`
  whose every use of e is `(key e)` `(val e)` `(first e)` `(second e)` `(nth e 0)` `(nth e 1)` has those reads
  replaced. A literal it cannot rewrite gives no arm: e under a binding form, e passed on whole, e in a map or set
  literal, or a parameter or binding of its own named `key` `val` `first` `second` or `nth` (`-f1-kv-shadows?`).
  Filter, remove and take-while pass the entry on. The first map or keep makes it a value, and from there the body
  is `-f1-body`'s step: a skip answers acc, a stop answers `(reduced acc)`, and F's answer is the new acc. The kernel's
  walk stops on a reduced answer and unwraps it. F's beta flag is read as `-f1-body` reads it: the owned sink pushes
  with `rt-accpush` or keeps `conj!`, and the tag inlines F.
- The test is a run-time one, so the emission needs no type. A sorted or array map (`prog-h-kv-map?` false) takes
  the door chain, which still mints a MapEntry per element.
- The description: `:cursor :map-kv` (`:counted :static`) where the source's type is a map and the mark holds. It
  reads `ty-summary` for a var, as step 4 does, so c-map (`m` let-bound) stays red until unit 1 §7 Q4 is settled.
  Laws: one `:law/entry-elide` for each reader of the entry, with premise `[:borrowed-read g i]` for a literal and
  `[:core-read g]` for core's read fn.
- `param-use` is unit 3's. ts/unit-3 `a6bd5c1aa` was merged here 2026-12-11 11:05 PM ET, on the coordinator's
  ruling. param-use is defined at analyzer.vs 9703, and its one caller, `pl-kv-reader?`, is at 10912. No `declare` is
  written, since a `declare` after the defn would publish nil over it.
- Unit 3's `a6bd5c1aa` also binds a destructured name as a part of the value, not the whole. That came from u5's
  report, made by reading the code: before it, `(fn [[k x]] x)` answered `:escapes`, so no destructured site took the
  map read. Unit 3 marks the fix not yet checked; it pins the case in its own test.
- Should turn on the probe pair: `u5_map_entries_test.vs` m-destr, m-val, m-key-filter and m-step (no MapEntry). The
  m-into-entries negative is left as written: `identity` is no reader, so it gets no mark and no arm. Also
  `u5_certificate_test.vs` c-map's `:law/entry-elide`, but not its `:map-kv`, which needs the type (above).

**Step 7, laziness: written 2026-12-11 (ET), unbuilt** (the same instruction as step 6's).

- THE LET-BOUND CHAIN (`analyzer.vs` `pl-let-source`, in F1's reader chain after `pl-sink-source`; the section sits
  above `pl-thread-walk`). Under the planner, `(let [b i … s CHAIN] BODY…)` is read as the same let without s, with
  CHAIN in s's one read. All of these must hold:
  - s is the last binding and a plain symbol, so CHAIN's names mean at the read what they meant at s.
  - CHAIN is a chain of stages (`f1-chain-arg?`) whose stage fns and source are plain (`pl-chain-plain?`: a
    symbol, a keyword, a number, a fn literal, or a `(range …)` of those), so evaluating it later runs nothing in
    another order. Both are read under every binding of the let (`f1-form-locals`), so a name a binding shadows is
    never read as core's.
  - BODY reads s exactly once (`pl-uses`). A quoted s is not counted. A binding or deferring form (fn, let, loop,
    for, doseq, delay, lazy-seq, future, …) that mentions s counts 2.
  - That read is a direct argument of a top-level body form that, with CHAIN in its place, is a site (`pl-site-with?`
    over `pl-top-site?`, the form or its thread-last expansion, through every gate the site has). The probe puts back
    any explain-mode note a gate leaves.
  - Unit 3's `own-of` answers `:owned` for CHAIN.
- The site's stages still pass its own gates. `l-escape-count`'s `(first s)` over a `swap!` stage is refused there
  (rule 2 for a chunked terminal), so the let is left as written and `first` still realizes 32.
- A chain read twice, captured, stored or returned keeps its lazy seq. In explain mode the let is recorded
  `:refused :shared-source` when one of its reads would have been a site (`pl-site-read?`), or when `own-of` does not
  answer `:owned`. c-escape `(let [s (map inc v)] [s (reduce + 0 s)])` gives that one description and no other:
  `(reduce + 0 s)` over a bare local is no site.
- The description: the site the reading made carries `:law/let-chain` with premise `[:owned s]`, ahead of
  `:law/thread-last`. Explain mode keeps `[s CHAIN]` in `pl-letsrc` while the rewritten let is walked, and
  `pl-holds?` (identity, not equality) picks the site that holds that CHAIN. The flag reaches `pl-laws` as the second
  element of `pl-ir`'s `ss`, now `[sink-source let-chain]`, which keeps both functions at eight parameters.
- `own-of` is unit 3's, on this branch since the `a6bd5c1aa` merge (2026-12-11 11:05 PM ET). It is defined at
  analyzer.vs 9687; its caller, `pl-let-source`, is at 12114.
- Should turn on the probe pair: `u5_legality_test.vs` an-escaping-lazy-seq-stays-lazy (its four reads are the
  library's, as written) and `u5_certificate_test.vs` an-escaping-source-is-refused.

**Step 8, certificates into records: written 2026-12-11 (ET), unbuilt.** The same instruction as step 6's applies. This step
is also a kernel port (`boot.vs`) and a records-tool change, so it reaches nothing before the probe pair and the
landing.

- The transport follows the `J` rows, not unit 1's dump-time `F` rows. A site belongs to the form whose walk lowered
  it, so the session takes the rows per form, as it takes the templates a form inlined. The rows are keyed by the
  form's first record, as `J` is.
  - Corrected 2026-12-11 10:50 PM ET, by reading and not yet run. The first version keyed them by the def's name,
    reasoning that F1's arm-1 helpers come before the def in its `(do h… form)`. That reasoning was backwards.
  - The session's `K` row for a form is `K rec0 <every record of the form> … <the gap name of its FIRST root>`
    (boot.vs `ses_put`, called with `rec0` and `(ses_nrec stg) − rec0`).
  - So the whole form, helpers included, is one unit that starts at `rec0`. That unit is named after the helper:
    `(defn f [n] (reduce + (map sq (range n))))` is the record `p/reduce__zhcap` (records.vs `entry-name`, measured
    2026-12-08). A `p/f` key would miss every fused def, while the `rec0` key lands where the `inline` lines land.
- THE PIPELINE CERTIFICATES, the analyzer's half (`analyzer.vs`, above `pl-top-site?`):
  - `pl-rows-arm!` resets the row accumulator, and `pl-rows-take` answers the form's rows as a vector form and
    disarms.
  - While the rows are armed, `pl-noting?` keeps the notes the description reads (`pl-off!`, `pl-thread`, `pl-chunk`,
    `pl-srcsink`, `pl-letsrc`), as explain mode does.
  - `f1-walk` lowers a site through `pl-row-emit`. It takes the notes first, so an inner site's walk starts from none,
    then lowers the site, then pushes `<k> <pl-ir description>`.
  - A refused candidate pushes its `:refused` map (`pl-row-off!`).
  - A form with no def name (a `_top/` or `__form` record) certifies its sites too: the key is its first record, not a
    name. A `pipeline-explain` walk pushes nothing: it describes sites that are never lowered.
- `pl-edn` prints the description on one line. A keyword keeps its namespace (`:law/cursor`, `:vs/pipeline`), and a
  string is escaped. `vs-form-to-string` does neither: it prints `:law/cursor` as `:cursor`.
- The session's half (`boot.vs`, a kernel port):
  - imports `compiler/vs.analyzer/pl-rows-arm! []` and `pl-rows-take []`, driver → corpus edges as `ses-load-now?`
    is, so no upcall;
  - arms the rows before stage 2, beside THE MACRO EDGE;
  - after the `J` rows, writes `Q <first record> 0 0 0 0 0 <k> <edn>` (tag 81; `Q` is one of the free tags unit 1 §1
    lists).
  - `docs/import-dag.md` is regenerated (`scripts/check-import-dag --write-doc`) with the probe pair, since the check
    reads assembled modules.
- The records' half (`records.vs`):
  - `row-tags` gains `"Q"`.
  - `units-of` collects `Q` rows by first record, as it collects `J` rows. Each unit reads them by its `:r0`, as it
    reads `:inline`.
  - Each unit gets `:pipeline`, and `record-text` writes `pipeline <k> <edn>` after the `inline` lines, in site order
    and unsorted. Unit 1's `type` line goes before them when it is written. The lines are inside `record-digest`, so
    a changed certificate is a changed record. That is why this step is a landing: every fused definition's record
    changes.
  - `pipeline-lines` answers a record's lines for unit 7's checker. `read-record` still steps over them.
  - `toolchain/records.py` is not updated, as unit 1 §2.6 decides for its line.
- Before any probe pair: the real compile now builds every site's description, which calls unit 1's `ty-summary` and
  unit 3's `row-of` / `own-of` / `param-use`. Units 1 (§2.3) and 3 must therefore be on the branch first. Unit 3 is
  on it: `a6bd5c1aa` was merged 2026-12-11 11:05 PM ET. Unit 1's merge waits for toby's commit of the step-5 env
  contracts, `ty-summary` and `ty-slot-types` answering nil / Any (the coordinator's ruling, out/u5.md 11:05 PM ET).
  The corpus's unresolved-callee gate would refuse the link otherwise. The cost of describing every site, in the by-form build's
  compile time, is a measurement for the probe pair, not an estimate made here.
- Green: unit 7's record check (TS-U5.6), not a VS test.

**The probe pair's change list (rule 22), frozen 2026-12-11 11:30 PM ET at `ts/unit-5` `c0a9a26ee`.** One link carries
all of it. The build is `vs build --link <work>` (procedure.md §1 step 7): the harvest of the stale set by the current
dev image and its records check, the kernel ports' re-encode, the linkstream and one link. Nothing below is built yet.

- **In the pair: corpus files the harvest recompiles.**
  - `src/vs/analyzer.vs`: unit 5 steps 1–8, in the places each step's block above names:
    - F1's gates and walk (steps 2, 4 and 6);
    - THE SOURCE'S TYPE and THE MAP READ IN PLACE, before `f1-emit` (steps 4 and 5a);
    - THE PIPELINE, the description, at 11615 (step 1);
    - THE PIPELINE CERTIFICATES, at 11912 (step 8);
    - THE LET-BOUND CHAIN, at 12012 (step 7).

    It also carries, merged, unit 3's effect-row and ownership sections (`a6bd5c1aa`) and unit 1's type tables and env
    contracts (`66bb369b9`).
    - Re-merged 2026-12-12 4:35 AM ET: ts/unit-3 at its last CHECKED commit, `60087ccea` (batch 17 checked; r27 267
      passed), on the coordinator's ruling (out/u5.md 4:28 AM ET: "re-merge ts/unit-3 at its last CHECKED commit when
      the link starts, and name it in U5 §8 in that commit"). It brings roster batches 11–17 (rows 257 → 341). F1's
      legality reads those rows (`pl-stage-rows` → `pl-call-row` → `row-of`). Clean merge; analyzer.vs auto-merged.
      Unit 3's unchecked batch 18 (`ea396dc1b`) is not in it. At the real link this is done again, at whatever unit 3
      commit is checked then.
    - Re-merged 2026-12-12 6:31 AM ET, before the probe-only variant's second link, by the same ruling: ts/unit-3 at
      `a7be07d89` (receipt §39; its in/u3.md 5:31 AM ET names it the probe pair's analyzer.vs, with records
      `6fc9adf12`, checked r30: 276 passed, 0 failed). It brings roster batches 18 and 19 (rows 341 → 378), the class
      fixes, the bare-spelling fix and those records. Clean merge (`git merge-tree` rc 0); analyzer.vs auto-merged.
  - `src/vs/macros.vs`: steps 3, 4, 5a and 6, the fold emitter's cursor, sink, exit and map-read arms
    (`auto-walk-fold` reads spec elements [10]–[14]).
  - `src/vs/jit_wasm.vs`: unit 1 step 1's rung trace (`f340b3051`, which came in with the unit 1 merge), not unit 5's.
- **In the pair: the kernel port.** `src/vs/kernel/wasm/boot.vs`, step 8's `pl-rows-arm!` / `pl-rows-take` and the `Q`
  rows. The build's kernel leg re-encodes it whole.
- **The record writer, and the front seed.**
  - `src/vs/toolchain/records.vs` (step 8's records half) is a front source (`src/vs/main/front.sources` line 20).
    The landing therefore carries a new front seed and packs. Those are the coordinator's, out/u5.md 11:50 PM ET.
  - The probe build does not depend on the front for it. Its harvest runs `session-start.wasm`, which the build
    compiles into its work dir under `tool-key`: the builder, the entry, and the sha of every `.vs` in
    `src/vs/toolchain`. So an edit of `records.vs` recompiles `session-start.wasm` (vs-build.vs 264–272, 1590–1600).
    The coordinator read this, and it is confirmed here by reading, not running. The probe log shows the recompile as
    `<work>/ss.log`.
  - Corrected 2026-12-11 11:49 PM ET. This list first said only `VS_UPGRADE=1` brings it in, from the front's own
    launch rule (aot/vs.c 2814–2825). That rule is the front's; the build compiles its own session tool.
- **Where the `Q` rows come from, and what that leaves out of this build.**
  - Only a session running the new `boot.vs` writes `Q` rows: `pl-rows-arm!` / `pl-rows-take` and tag 81.
  - The harvest that links the probe pair compiles with `--builder`, which defaults to the tree's CURRENT pair,
    `src/vs/kernel/wasm/valuescript.wasm` (session-start.vs 35, 103). Its `boot.vs` has no `Q` rows, so no record
    this build writes has a `pipeline` line, though its writer would keep them. Read, not run.
  - So the certificate lines first appear in a session whose builder is this pair. The landing's re-mint by the new
    builder is one; consumer 4 below is the lane's one-file check of it.
- **Blocker named before the build** (the coordinator, out/all.md 11:35 PM ET: "A lane harvest of jit_wasm.vs reads
  stale until it lands"). This branch carries a `jit_wasm.vs` change, so its harvest includes that file. `vs build`
  refuses to link past `stale 0 · doubled 0`. So this pair links after main moves AND after the universe re-mint by
  the shipped builder lands, or it fails at the records check on `jit_wasm.vs`. This is inferred from the
  coordinator's measurement and not yet run here.
  - CONFIRMED by the coordinator: out/u5.md, 12:15 AM ET 2026-12-12: "your link waits for main to carry the universe
    re-mint, because your harvest includes jit_wasm.vs".
  - out/all.md, same time: the first main move is the current landing's packs, and units 3 and 4 go on it. The
    second is the universe re-mint, and units 1, 2, 5 and N go on that one.
  - So on the first move this branch merges main and builds nothing. On the second it merges main and links.
  - The re-stamp itself is blocked (out/all.md 3:56 AM ET: the eve family's mint exceeds the session's 2 GiB slab;
    a kernel fix, a new pair and the re-stamp redone come first). So a **probe-only variant** runs meanwhile. The
    coordinator ruled it at out/u5.md 4:28 AM ET: "Yes, the probe-only variant: a scratch worktree, never pushed to
    ts/unit-5, with f340b3051's jit_wasm.vs hunk reverted and the two trace sites reading no rung entries."
    - It removes exactly two things. (1) `src/vs/jit_wasm.vs` is set back to main's (`1a649fd6b`), dropping unit 1's
      11 rung-trace lines. (2) In analyzer.vs, `pass-trace-arm!`'s call `(vs.jit-wasm/rung-trace-arm! on)` becomes
      `nil`, and `pass-trace-take!`'s `(vs.jit-wasm/rung-trace-take!)` becomes `[]`. Those are the only two
      analyzer.vs sites that name the rung trace. No u5 test or bench uses the pass trace.
    - Its harvest then never touches `jit_wasm.vs`, and it links on main's records with the check unchanged, as unit
      4's did. It is run alone, in the background, with a log, and its consumers are 1–4 below.
    - The real probe pair, carrying everything in this list, is still built when the re-stamp lands. That second link
      is the price of seeing unit 5's own defects before it.
- **The probe-only variant's first link, measured 2026-12-12, and what it found.** Scratch worktree, never pushed:
  `u5-probe-variant` `b44b6f3c6` over `cebbabec1`.
  - The link: `VS-BUILD linked …/u5probe-work/link/byform.wasm f7bd4353f8022b45 (05:43:19 AM ET)`, rc 0, 22,742,405 B,
    1393 s for the whole re-run (the front rebuild on a dirtied tree, the plan, the check, the link). Its plan read
    stale 0 and harvested nothing; the first run's HARVEST had read stale 0 at RECORDS-CHECK 5:13:36 AM ET.
  - Consumer 1, 5:43:29–5:50:26 AM ET: `VS-TEST: files=8 pass=0 fail=0 walled=8`. Every file stopped
    `compile rc 75: X 2 0 <801..977> host.construct-0`, a stage-2 trip in the builder. The shipped pair compiles and
    runs the same file (u5_take_count: 23 passed, 16 failed, 33 s), so the trip comes with this pair's analyzer.
  - **Defect 1, unit 5's: the stage rows were sets.** Localized by 25 one-form compiles on the pair
    (`VALUESCRIPT_PATH=<pair> bin/vs compile <f>.vs -o <f>.wasm`, each alone under the lock). Every site that reaches
    `pl-legal` trips in about 1 s with `X 2 0 <pages> host.construct-0` rc 75: a reduce or count over a lazy map,
    filter or take; `(into [] (map inc v))`; a literal, local or impure stage fn; and the no-fuse twins. That includes
    `(count (take n v))`, whose rows are all empty and ask unit 3 nothing. Every form that reaches no `pl-legal`
    compiles in 27–38 s: `(take n v)`, `(reduce + 0 v)`, `(reduce + 0 (drop n v))`, `(transduce (map inc) + 0 v)`,
    `(reduce + 0 (eduction (map inc) v))`, `(reduce + (map inc v))`, and a reduce whose `map` is a shadowed local.
    - The producer, read, then run: a zero-argument `(hash-set)` in a member lowers to `vs.core/-c2-hash-set0`
      (core.vs 3482), whose `(js/Array.)` is the unarmed host.construct-0. The comment on its sibling `-c2-hash-map0`
      names the same trap. A `(hash-set)` in program code runs (probe w3, PASS on the pair). Main's member corpus
      builds no set: 0 `(hash-set` calls and 0 `#{}` literals in analyzer, macros, compiler_utils and ir.
    - Why the no-fuse twins trip too: `f6-fwd-walk` calls `f1-site`, and its skip set (quote, syntax-quote, var,
      declare) does not include `no-fuse`.
    - Fixed here: a row is unit 3's label bits (`pl-row-bits`, which is row-of's computation without `eo-labels-set`),
      `pl-row-within?` a mask test, a take's row and the builder F's row 0, random-sample's 16, and `pl-row-form`
      writes the same keyword vector from the bits. No set is built on the planner's path.
  - **Defect 2, in unit 3's walk as a member: an `assoc` onto a vector.** The fixed planner calls unit 3's walk
    (`eo-form-in-env`, `own-of`, `param-use`) inside the builder. That walk had never run in a linked compiler: its
    tests ran in a dev-image session (receipt §10, §13; r30: 276 passed), where the same calls ran. Probes on the variant
    pair, each a program calling the pair's members (`VS_TEST_DIR=<dir> VALUESCRIPT_PATH=<pair> bin/vs test -v`,
    alone under the lock, 6:20–6:32 AM ET):
    - PASS: `vs.reader/read-string`, `eo-env-frame!`, `eo-label-name`, and `eo-form-in-env` over `1`, `(inc 1)`,
      `(fn [x] 1)`, `(let [x 1] (inc x))`, and `(inc y)` with `y` a local.
    - WALL `host.construct-0`: one test (w1) of `eo-form-in-env` over five fn literals, the last of which throws an
      `(ex-info "e" {})` (read, not run: the throw escapes that map's root through `eo-m!`); and `row-of` (its
      `eo-labels-set` builds a set).
    - The discriminator: `(eo-frame-reset!) (eo-root-make! 0 0) (eo-m! 0 1)` WALLS `host.construct-0` (y1), and the
      same frame without `eo-m!` PASSES (y2). `eo-m!` is one `(assoc v r x)` onto a root-state vector. core.vs's
      `-c2-assoc3` (3456) evaluates `(js/Array.)` for any collection that is not an array map, so every member
      `assoc` onto a vector trips. docs/compiler-members.md's table lists `assoc` among the member trips.
    - Fixed here, in unit 3's section, as its own commit so unit 3 can take it unchanged: `eo-vset` (beside
      `eo-vadd`) rebuilds the vector with `conj`, and the thirteen `assoc`s onto vectors in the section call it. These
      are the root-state writers (`eo-m!`, `eo-p!`, `eo-flag!`, `eo-hold!`, `eo-hold-parts!`, `eo-rh-add!`,
      `eo-rph-add!`, `eo-child-add!`), `eo-recur`'s loop slot, `eo-table-push!`, `eo-classes-note!` and
      `eo-note-arities!`.
    - Left to unit 3, its summary-as-data surface, which no compile reaches: the two `assoc`s onto maps
      (`eo-infer-source`, `eo-binding-classes`; past eight entries a map takes the same arm), and the `(hash-set)`
      of `eo-labels-set`, `eo-cells-set` and `eo-latent-set` (defect 1's trap). Its tests call those from a program
      on a linked pair, so they would wall there the same way.
- **The variant's second link: the change list (rule 22), frozen before it starts.**
  - `d1e005ff0`: the stage rows as bits (defect 1).
  - The ts/unit-3 re-merge at `a7be07d89` (above).
  - This commit: `eo-vset` in unit 3's walk (defect 2).
  - The variant's own commit, carried over: `jit_wasm.vs` back to main's and the two trace sites (above).
  - The consumers are 1–4 below, in order, on the new pair.
  - Lost time, charged: the first variant link, 1393 s. Defect 2 was foreseeable by reading: the member table names
    `assoc`, and unit 3's walk was run on the builder's path for the first time by this unit's planner without being
    read against it. Defect 1 (`(hash-set)`) is not on the table.
- **Consumers, in order, on the pair.**
  0. **The probe pair.** `--link <work>` without `--land` stops at `<work>/link/byform.wasm` (vs-build.vs 1682–1683).
     Installing it is `--land`, the coordinator's. A run is pointed at it by `VALUESCRIPT_PATH`, the front's override
     of the builder artifact (src/vs/main/build.vs 70–72). Unit 4 ran its probe pair this way
     (docs/receipts/2026-12-11-ir-meta-set/README.md 51).
  1. The u5 red tests:
     `VS_TEST_DIR=$PWD/test/xfail/type-system/u5 VALUESCRIPT_PATH=<work>/link/byform.wasm bin/vs test -v`.
     - Expected to turn: each step's "Should turn" rows above.
     - Expected to stay red until unit 1 §7 Q4: `u5_certificate_test.vs` c-vec `:vec`, c-vec-map `:source-count` and
       c-map `:map-kv`.
     - The expected values of the rows marked "the JVM re-check" are JVM Clojure 1.12.0's (above), so no re-check is
       left before they move.
  2. The parallel policy, measured on the pair as the operator ruled:
     `VALUESCRIPT_PATH=<work>/link/byform.wasm bin/vs run --max-threads 4 test/perf/pipelines/par_stop_bench.vs`
     (§8 above, "The instrument").
  3. The cost of describing every site, now that step 8 does it on every compile. It is measured as an A/B with the
     switch named, and the switch is the builder. Run a one-file harvest of `analyzer.vs` alone into a scratch root
     through session-start (`harvest <path>=<logical>`): once with `--builder` the current pair (95a011ef,
     `src/vs/kernel/wasm/valuescript.wasm`) and once with `--builder <work>/link/byform.wasm`. Same box, nothing else
     running, walls compared. Measured, not estimated.
     - Corrected 2026-12-12 5:20 AM ET. This line first compared "the harvest's compile time of `analyzer.vs`" with
       the coordinator's 9:57 PM ET whole-file harvest (413 s, out/u5.md 5:14 AM ET). Neither measures step 8: a
       harvest compiles with its `--builder`, which defaults to the current pair (session-start.vs 35). So the link's
       own harvest runs main's analyzer over this branch's source, and the 9:57 harvest ran 3282935ca5c's. Read from
       the probe-only variant's build log (`HARVEST: … minter 95a011effe3a3f6b`).
  4. The certificate lines, end to end: session-start's harvest of ONE fused file into a scratch records root, with
     `--builder <work>/link/byform.wasm` (session-start.vs 35). It reads back the file's records'
     `pipeline` lines (`vs.toolchain.records/pipeline-lines`). This is the done bar's "each fused site writes its
     certificate" seen before the landing. Unit 7's record check (TS-U5.6) stays the gate.
- **A change found after the build starts** waits for the next build unless the build is stopped and restarted
  carrying it (rule 22).


**Consumer 1 on the variant pair, measured 2026-12-12 (ET).** The variant is `u5-probe-variant` 94d752d5d over
`ts/unit-5` 0aa0a5327; its pair is 82ff6974d57a69eb.
- The command: `VS_TEST_DIR=$PWD/test/xfail/type-system/u5 VALUESCRIPT_PATH=<work>/link/byform.wasm bin/vs test -v`.
  It answered `VS-TEST: files=8 pass=1 fail=7 walled=0` in 825 s (6:55–7:08 AM ET): 503 assertions passed and 29
  failed.
- Per file, passed/failed: certificate 26/4, early_exit 11/5, legality 120/1, map_entries 8/4, sink_only 19/10,
  sources_certificate 58/3, sources 222/2, take_count 39/0.
- The per-assertion detail: `bin/vs run --max-threads 1 <file>`. The test verb runs one thread
  (`par_light_steps_test.vs`'s header). A `vs run` without the flag runs on the mesh, and the allocation tracker does
  not count a worker's blocks, so the allocation rows read from a mesh run are not the test's numbers.
- How the reds graded on the variant. Each is re-derived on the base pair below before any fix is designed (the
  phantom rule).
  - The Double `:stage`, 3 reds: certificate:64 `(= 0 0.0)`, sources_certificate:135 and 140 `(= 1 1.0)`.
    - Every refusal's `:stage` is a Double; every `:stage` inside `:laws` and every `:site` is a Long.
    - Not the producer, by probe:
      - a program loop returning its counter answers a Long (s1);
      - the member `pl-take-never` answers Long 1 (s7b);
      - program code's makeVector→formNth, a program atom, and the member atom `pl-off` all answer Long (s11).
    - The mechanism is not localized.
  - legality an-impure-stage-keeps-the-chunked-order, 1 red: red on main as well (the correction under step 2).
    - Ruled out, by reading:
      - C9 (the rf has no RF code);
      - F6's arm A (it needs `partition-all`);
      - `f6-lin-site` (it keeps the source as written);
      - PAR (it judges only F1-accepted sites).
    - The producer is not found yet.
  - sources_certificate an-early-stop-is-not-split, `(= :frame :tag)`: step 6 makes the first sink's exit `:tag` (s5:
    the x-first site `:exit :tag` with `:law/reduced-tag`, 4 = 4 blocks). The step-3 row predates step 6, so the
    row is stale.
  - early_exit, 5 reds. s13 replicates the harness:
    - the chain site allocates one class-3 (32 B) box at 10^8 and none at 10^4, so the site boxes its bound once when
      it is large;
    - the xf site boxes once at both sizes.
  - map_entries, 4 reds.
    - s13: the `m-kv` reference reads Δ 2005 cold and Δ 2064 warm. The fused sites read Δ 2064, the same class by class
      (s6). So the reference is measured cold, and the sites are not over it.
    - m-key-filter (1500) compares against a reference that does not do the same filtered additions.
  - sink_only, 10 reds, on one thread.
    - The scalar sinks are flat in n but above the row's ≤4: reduce +20, `->>` 20, transduce 12, count 24.
    - `some` when not found: 2011/4011, one block per element.
    - The set sink: fused 66 against 33 per 2000.
    - d0: map-filter 5, map 13, mapv-filterv 45. The inner vector is built, so the read-once sink is not applied.
  - sources, 2 reds.
    - s30 `(reduce + 0 (range n))`: 57 against 74 on one thread.
    - s41 `(reduce + 0 (take n (iterate inc 0)))`: 250 against 2140, unfused, though the description names it a site.

**The base pair's change list (rule 22), frozen 2026-12-14 (ET) at `ts/unit-5` 04410bbdf (pushed).** On the coordinator's
10:57 AM ET order: "Merge the base. … Build your pair on the base now. … Then consumer 1, and grade the reds,
including whether L2's analyzer is the Double-for-integer producer."
- The merge: base `claude/brave-babbage-fnyrq0` 9fdefce30cc into `ts/unit-5` 3f099f0a31b. The base carries:
  - main 0f57675ede0;
  - `ts/unit-1` 30486e37919, with units 1, 2 and 7;
  - the accconj fix (a builder `conj` on a set goes to the kernel's set conj).
- The two conflicts, each resolved by keeping both sides:
  - `src/vs/kernel/wasm/boot.vs`: unit 5's Q rows (`pl-rows-arm!` / `pl-rows-take`) beside unit 2's X rows
    (`ty-typed-rows-arm!` / `ty-typed-rows-take`), in the imports, the arms and the takes.
  - `src/vs/toolchain/records.vs`:
    - the row tags gain Q, X and F;
    - `units-of` keeps `:qs`, `:xs` and `:tys`;
    - `record-text` writes the `inline`, `type`, `typed` and `pipeline` lines, in that order. Every reader of these
      lines matches by prefix, so the order is free (`typed-lines`, `pipeline-lines`, `record-type`, the u2 tests).
- `release/RELEASE.edn`: main's copy, then `bin/vs release caps-change /home/user/valuescript`, as the order says.
  The verb takes the tree, and an absolute path: `.` answered `REFUSED: no RELEASE.edn`. It answered "RELEASE
  caps-change 0.9.6: 1 :cap-changes row(s) · vs/analyzer", and the result is byte-identical to the base's file.
  Tier 1 passed on the merge commit (`TIER1: GREEN`, 11:14–11:19 AM ET).
- No unit 5 fix is in this pair. It re-derives the 29 reds above at the new pin before any fix is designed.
- Unit N is not in the base: L1 b9472235d0 and L2 29cf959c75 are not ancestors of it (`git merge-base
  --is-ancestor`). So a Double on this pair is not L2's.
- Charged up front: the fixes are the next build's change list, frozen after the grading. That build is one more
  link. The re-derivation rule puts a measuring pair before any fix.
- The build: `flock <scratch>/bigjob.lock bin/vs build --link <work>`, after `bin/vs build --plan`, alone, in the
  background, with a log. Then consumer 1 above, then the detail with `--max-threads 1`.

**Consumer 1 on the base pair, measured 2026-12-14 (ET).** The pair is 5a89a0fd3bf31419, built from the change list
above plus the merge of 8e785842e8b; its harvested records are 6a60cd137.
- The command: `VS_TEST_DIR=$PWD/test/xfail/type-system/u5 VALUESCRIPT_PATH=<work>/link/byform.wasm bin/vs test -v`.
  It answered `VS-TEST: files=8 pass=0 fail=5 walled=3` in 637 s (12:22:33–12:33:10 PM ET).
- Per file, passed/failed: certificate 26/4, early_exit 10/6, map_entries 8/4, sink_only 18/11, sources_certificate
  58/3. Walled: legality, sources and take_count.
- The source map. On this pair every `vs run` of a u5 file, and `bin/vs compile` of legality, fails at the
  source-map attach: "the source map was not attached: out of memory: no memory left in the slab, building a
  vector". Shipped 5764db2f2 attaches it for u5_map_entries_test. The detail below is read with `VS_SOURCEMAP=0` and
  `--max-threads 1`. Its producer is not found (the base or units 3 and 5); the coordinator was asked to run the same
  file on the unit 1 landing pair.
- The walls:
  - legality: the attach above (compile rc 1). Without it: 120 passed, 1 failed. The red is the chunked order of a
    local M under `(reduce F I (map M V))`. P6's rm-site fused it ahead of unit 5's site and never asked §2.5.
  - take_count: q11, `(transduce (comp (map inc) (take n)) (fn [a b] (+ a b)) 0 v)`, links a module that does not
    validate: "type mismatch in call, expected [i32, i32] but got [i32, i64]", num-lt given the bound raw. That is
    the bound-edge defect the base's 4a1a7c12c1e fixes (unit 3's 0d0df8a48, the same message). q7,
    `(transduce (comp (map f) (take n)) + 0 v)` with f a parameter, fails at emit (`emit-gap`, rc 77) and compiles
    on the variant and on shipped; not localized.
  - sources: form 85 calls `vs.core/frame-slot-offset`, unresolved. z1, `(reduce + 0 (take n (iterate inc 0)))`:
    the base's `__zhsp-rel` calls it through `u.d2`, where the variant reads the slot inline. Not localized.
- The reds, graded:
  - The Double `:stage` (certificate `(= 0 0.0)`, sources_certificate `(= 1 1.0)` twice) is on this pair too. Unit N
    is not in it, so L2's analyzer is not its producer.
  - legality's chunked order: the producer is P6's rm-site (above).
  - early_exit, 6 rows: every row read 9 at 10^4 and 11 at 10^8. Measured (scratchpad ee2, one thread): the
    difference is n's representation, not the source's size. 10^4 is a raw scalar and 10^8 a box. The harness's
    literal 10^8 boxes once inside the count, and `(long n)` of a boxed n of 65,536 or more allocates one box
    (`(let [e (long n)] (< 0 e))`: 0 at 10^4, 1 at 10^5, 1 at 10^8; `(int? n)` alone: 0 at all three). At 10^5
    against 10^8 the chain, transducer and reduced rows read 11 and 11. The JVM boxes both sizes.
  - map_entries, 4 rows: the s13 measurement above holds (a cold reference, and a key-filter row compared against
    an unfiltered reference).
  - sources_certificate an-early-stop-is-not-split: `(= :frame :tag)`, the row predating step 6 (above).
  - certificate `:vec`, `:map-kv`, `:source-count`: each source is a local bound to a literal, and the walk reads no
    local's type (§2.4, THE SOURCE'S TYPE: the walk runs before unit 1 infers the root).
  - sink_only, 11 rows:
    - transduce reads 949 allocations at 2,000 elements and 1,757 at 4,000 (the variant: 12 and 12). The site goes
      to PAR (`:par true`), so the fused loop is the step closures `prog-h-fold-site` runs. On this pair those
      closures have no rung code: p-xsum's slice closure is 887 lines with 0 i64 ops, against 4,223 lines and 619
      i64 ops on the variant. The sum is boxed every element. The top-level defns compile alike on both pairs.
    - The rest are the variant's rows: scalar sinks flat but above 4 (reduce + 20, `->>` 20, count 24); `some` not
      found 2011/4011; the set sink 66 against 33; d0 5, 13 and 45.
- Fixed in source for the next pair:
  - rm-site asks §2.5 first (`rm-legal?`): a site P6 would fuse is fused only when unit 5's legality holds with the
    same F and M (`pl-legal` over a one-stage map chain). A local M is refused (`:impure-stage`) and runs as written.
    P6's test keeps its answers; its local-M deftest is renamed, and JVM rows pin map's chunked order (780 and
    `[[:m 32] [:f 32] [:m 8] [:f 8]]`; a stop at 3 after 32 m calls, at 35 of 100 after 64).
  - `pl-off` stores plain pairs `[[reason stage] row]`, not a make-vector read back by form-nth. The cause of the
    Double is inferred (the round trip is the one place the stage passes through a built form); the pair checks it.
  - early_exit compares 10^5 with 10^8, so n has one representation on both sides; the ratio stays 1000× and 10^5 is
    under range's eager bound.
  - sources_certificate's row reads `:tag`.
  - The merge of 4a1a7c12c1e (6b626abd6).

**The 2026-12-14 numbers, voided; one producer re-derived (2026-12-16, ET).** The coordinator measured three base
defects after that grading (ts/mailbox out/all.md, 12-14 1:13 PM to 9:36 PM ET):
- pairs built from the base took the core walk's coarse fallback. A 3-line program's E row read `E 876 13650 33687905
  0` on 5a89a0fd and on 3c005792a730436f (the pair built at b9fd8e0df, 12-14 1:14-1:35 PM ET), where field 3 must be 0;
- a `{:vs/lang true}` defn read a FLOAT64 box's low word as its int;
- the uni frame handed w5-frame-def-set! the def's name as a string, so every fn def fell to def-module-for, with
  every scalar boxed.

So every number above is void, its allocation counts included, not only the walls, sizes and speeds. That includes the
transduce row's closures with 0 i64 ops. Consumer 1 is re-graded on the pair built from main 7a1a33a5e97 (landing
#19), at ts/unit-5 4242cc5db0.

The `some` row's producer, re-derived on main's installed pair (12-15 2:05 PM ET, scratchpad sk8):
- the hand-written `(reduce (fn [a x] (if (> x 100000) (reduced x) nil)) nil (map inc v))` reads class 3 = 2002 at
  2,000 elements and 4002 at 4,000;
- with 60000 it reads 2 and 2.

The test arm called num-gt over r.bi of K, and r.bi boxes a K past the raw range at each evaluation. Neither the
stage fn nor fusion is the cause:
- a warm `(defn c-lit [x] (> x 100000))` costs 0 a call;
- a let-hoisted K still costs one an element.

The fix is THE INTEGER-LITERAL ORDER TEST, jit_wasm `w5-ordk-box-test?` with its backend.vs twin `d-ordk-box-test`
(2ab853a44). It is pinned by test/vs/u5_ordk_test.vs.

**The unit checked against this spec by reading, and what that reading wrote (2026-12-18, ET). NOT BUILT, NOT TESTED.**
The tree is the agents' worktree of 97c8a4f76d7. Nothing in this entry has been compiled or run. The one check made is
a paren count of each edited file (depth 0; `analyzer.vs` 2,632 top forms before, 2,635 after: one `declare`, two
`defn`s). Every sentence below about behavior is a reading of the code.

- **The check, step by step.** Each definition this section names for steps 1 to 8 is in the tree:
  - step 1: `pl-on?`, `pl-cursor`, `pl-ir`, `pl-laws`, `pl-note!`, `pl-explain` (`analyzer.vs`);
    `expand-pipeline-explain` (`macros.vs`); the trigger in `f1-has?`.
  - step 2: `pl-row-bits`, `pl-call-row`, `pl-legal`, `pl-chain-silent?`, `rm-legal?`; the gates in `f1-site0`,
    `f1-view-site` and `f1-into2`; `xf-chain-gate!` / `-auto-chain-ok?` (`macros.vs`).
  - step 3: `pl-range-parts`, `pl-gen-parts`, `pl-stepless?`, `pl-par-refuses?`, `pl-par-pre`; `-f1-armr`, `-f1-armg`.
  - step 4: `pl-empty-target?`, `pl-sink-kind`, `pl-into-target`, `pl-sink-source`; the sink in `auto-walk-fold` and
    `-f1-body`.
  - step 5a: `pl-kv?`, `pl-kv-readers`, `pl-stepless-kv?`; `-f1-kv-arm`.
  - step 6: `pl-exit`, `pl-mentions-reduced?`; `-f1-tag-step`.
  - step 7: `pl-let-source`, `pl-let-last`, `pl-uses`, `pl-holds?`.
  - step 8: `pl-rows-arm!`, `pl-rows-take`, `pl-row-emit` (`analyzer.vs`, imported by `boot.vs`); `pipeline-lines` and
    the `Q` tag (`records.vs`).
  - the integer-literal order test: `w5-ordk-box-test?` (`jit_wasm.vs`), `d-ordk-box-test` (`backend.vs`).
- **Three places where written code could not be reached.** Each is a reading; none was watched fail on a pair.
  1. *The split dropped the owned sink.* `par-emit` rebuilt the sequential arm of every site it takes as a
     `"reduce"` over a temp bound to INIT. `pl-sink-kind` reads the transduce mode and the `(transient T)` form, so
     that arm had no sink: a `conj!` call and a reduced test an output, and no sized builder. PAR takes every into
     whose stages are pure, which is each into of `u5_sink_only_test.vs`.
  2. *The nest never fired the walk.* `f1-has?` fires on reduce, transduce, into, count, first, some and
     pipeline-explain. A form holding only `(mapv f (filterv p X))` never reached `f1-walk`, so `pl-sink-source`'s
     reading of the nest was never asked. This agrees with the 2026-12-12 note "The inner vector is built, so the
     read-once sink is not applied".
  3. *The releasing walk took the written iterate first.* ZH runs ahead of F1, and `zh-sp-f1-takes?` left a reduce
     to F1 only over `(range …)`, `(vec …)` or a vector literal. So `(reduce F I (take n (iterate g x)))` went to
     zh-sp and the gen arm was not reached for a reduce chain. The z1 and s41 rows above name `__zhsp-rel` in that
     form; their counts are void, the callee name is what is read here.
- **Written 2026-12-18, NOT BUILT, NOT TESTED** (all in `src/vs/analyzer.vs`; no other source file is edited):
  - `par-emit`: for an into site whose F is `conj!` as written (`own`), the sequential arm is the site's own
    transduce over its own `(transient T)`, so `f1-emit` hands the emitter the sink. The temp for INIT is not bound,
    and the engine's accumulator is a builder made at its call. A rerun then fills a builder of its own; before, it
    reduced into the temp the engine had already combined slices into.
  - `f1-has?`, with a `(declare pl-on?)` above it: under the planner, a mapv / filterv call whose collection is a
    mapv / filterv call fires the walk, and so does `(every? P C)`. A lone mapv or filterv fires nothing.
  - `zh-sp-f1-takes?`: under the planner, a site whose cursor is `"gen"` is F1's.
  - `pl-sink-source`: `(count (sequence XF X))` is read as `(reduce (fn [a x] (inc a)) 0 (sequence XF X))`, the view
    site with its own gate (row `count-sequence`). The description is the count sink's, with `:law/sink-source`.
  - `f1-sink`, `pl-ctx`, `pl-laws`, `pl-ir`: under the planner `(every? P C)` over a chain is read as
    `(reduce (fn [_ x] (if (P x) true (reduced false))) true C)`, P bound as some's is; `:ctx :every`,
    `:law/sink-every`, a scalar sink (§2.6, §2.7, §2.8).
  - `pl-rf-clause`, `pl-transduce-lit` (new), read in `f1-walk` after `pl-let-source`: a transduce whose reducing fn
    is an unnamed literal with one two-parameter clause and one one-parameter clause is read as the one-arity applied
    to `(reduce <the two-arity> INIT (eduction XF X))`, when every stage slot is a symbol, a keyword, a fn literal or
    a number and the inner reduce is a site (row `transduce-fn`). The description is the inner reduce's
    (`:ctx :view-reduce`); §2.8 has no law for the split, and unit 6 and unit 7 need one before such a site's record
    line is checked.
  - `test/xfail/type-system/u5/u5_readers_test.vs` (new, parked; 6 deftests, gap ids TS-U5.1 and TS-U5.4): each
    reading above against its `no-fuse` twin, the into sites on both sides of the engine's 4,095, and flat
    allocations for the three scalar readings. Its few written values are Clojure's by reading, not by a run.
- **Not written, each with its reason.**
  - `:cursor :vec`, `:cursor :map-kv` and `:prealloc :source-count` for a let-bound local (c-vec, c-vec-map, c-map),
    and the typed cursors of §2.4 (`Vec` alone, a `Range` value, `:str`, `:list`). Each needs the source's type at the
    walk. The walk runs on reader forms before the root is inferred (`auto-walk-analyze`: `f1-walk-top`, then
    `vs-analyze`); `ty-slot-types` answers the frame of the last root inferred, which is another form's; the tree has
    no map from a form to its node, and unit 1 has no reader of one form in an environment (`ty-infer-src` takes a
    whole source). Also, `pl-ir` says `:dispatch` for a site PAR takes over anything but a written range, and by
    `par-site?-judge`'s reading c-vec and c-map are such sites (pure stages, no ordered step).
  - `cat` read as `mapcat identity`: §7 question 2 recommends it and §5 lists `cat-xf` among the rows the unit does
    not claim. It needs the same change in two step readers (`f1-site0`'s transduce arm, `f1-xf-steps`) and a law
    §2.8 does not have.
  - A take bound written unboxed (a literal, or a call): this section says "Not measured". No row shows the temp
    boxes the counter, and a call's value is not known to be a Long at the walk.
  - `frequencies` as a `:map` sink: C9 reads `(frequencies …)` ahead of F1 (`f6-c9-has?`), and core's
    `prog--frequencies--1` is a persistent-map loop. No row or test of this unit reads it.
  - `run!` as a context: see the next point.
  - A non-empty or fresh-call target T (§2.6): the emitter's owned builder is made empty (`rt-accnew`,
    `rt-acc-sized`), and seeding it changes what the sized capacity means. No row or test reads it.
  - Step 9 (5b): §3 takes it only on step 5a's measured row, and no valid measurement of that row exists (the
    2026-12-16 entry).
- **Found wrong in this spec.**
  - §2.5 rule 1 names "`run!` with one" (a transducer), and §2.2 lists `run!` as an element context. Clojure
    1.12's `run!` is `[proc coll]` only; it takes no transducer.
  - §3 says steps 3 and 4 turn rows of `u5_sources_test.vs` and `u5_sink_only_test.vs` that the code as written
    could not reach (the three places above).
  - §8's step 4 says "the allocation rows do not depend on" the source's type. That holds, but they did depend on
    PAR's sequential arm keeping the sink, which this section did not say.
- **Seen by reading, not fixed, not measured.** `prog-h-fold-site` reruns the site when a unit deopts (code 2),
  after earlier units may already be combined into the accumulator. For a written `(reduce conj! (transient []) (map
  f v))` that accumulator is the one transient `par-emit` binds once, and the rerun reduces into it again. The into
  sites no longer share it (above); a transient INIT the author wrote still does.
- **The parked tests, by reading.** "Meant to" says what the code is written to do; no row has been run.
  - `u5_certificate_test.vs`: meant to turn any-source-dispatches, impure-stages, reduced-is-a-tag-for-a-literal-rf
    and an-escaping-source-is-refused. the-ir-names-source-stages-and-sink stays red on `:vec`, `:source-count` and
    `:map-kv` (the source's type, above).
  - `u5_early_exit_test.vs`, `u5_legality_test.vs`, `u5_take_count_test.vs`, `u5_sources_certificate_test.vs`: meant
    to turn whole; nothing in them needed new code by this reading.
  - `u5_sources_test.vs`: meant to turn whole. Its take chain over an iterate needed the `zh-sp-f1-takes?` change.
  - `u5_sink_only_test.vs`: the per-element rows of the vector, set and read-once deftests needed the `par-emit` and
    `f1-has?` changes and are meant to turn. The absolute rows (`d0` ≤ 4, scalar sinks ≤ 4) depend on the split's
    constant a call (the rerun thunk's closure, the go test's calls), which no reading settles.
  - `u5_map_entries_test.vs`: meant to turn whole; nothing in it needed new code by this reading. Its references
    are warmed and the key-filter row has its own reference (`m-kv-even`), which the 2026-12-12 grading asked for.

**The second reading of the unit, and what it wrote (2026-12-18, ET, second wave). NOT BUILT, NOT TESTED.** The tree
is the agents' worktree of 97c8a4f76d7 with the nine first-wave patches staged. Nothing in this entry has been
compiled or run. The one check made is a paren count of each edited file (depth 0; `analyzer.vs` 2,649 top forms
before, 2,664 after: one `def`, two `declare`s, twelve `defn`s; `macros.vs` 670 before and after; the new test file 71).
Every sentence below about behavior is a reading of the code.

- **The rerun over a mutated accumulator (the entry above, "Seen by reading, not fixed"): not reachable. No code is
  changed for it.** The shape is as that entry says: for a site that is not an into (`own`), not the two-arity reduce
  and whose INIT is no number literal, `par-emit` binds INIT once (`pi`), and both the engine's combine (`par-rf`:
  `(F acc x)` over each slice's outputs) and the rerun thunk's sequential site (`seq-init`) use it. A written
  `(reduce conj! (transient []) (map f v))` is such a site. What cannot happen is the rerun:
  - `vs.core/prog-h-fold-site` (core.vs:18720) calls `(rerun)` only on a unit's code 2, and a unit answers 2 only
    when its slice fn throws a value whose `:data` holds `:vs.fold/deopt` identical to `prog-h-fold-deopt-mark`
    (core.vs:6838). The one producer of that value is `vs.core/prog-h-fold-deopt!` (core.vs:6840).
  - Its callers, by a grep of `src/vs`: `prog-h-c9-arith` (core.vs:19417-19419), the slice fns of `prog-h-c9-vsum`
    (19903) and `prog-h-xfc-slice` (19923), and the STEP `f6-c9-slice-form` writes (`analyzer.vs`). Each runs
    inside a slice fn of its own C9 engine call, whose unit catches it — also on a worker, where
    `prog--thread-pmap--2` (core.vs:6812) runs the same unit in line. C9's combine never throws it
    (`prog-h-c9-arith-c`, `prog-h-c9-comb` answer `(reduced :vs.fold/c9-deopt)`).
  - PAR's own slice fn is `(fn [c] (persistent! <F1's loop of (reduce conj! (transient []) CHAIN)>))`. F1's arms
    (`auto-walk-fold`, `-f1-arm2`, `-f1-arm3`, `-f1-armc`, `-f1-armr`, `-f1-armg`) hold no deopt call; F6's
    producer refuses `conj!` (`vs.macros/f6-combiner-op`: + * min max conj). That leaves the stage fns, and
    `par-site?-judge` admits only stages `f1-step-pure?` calls pure: `throw` is impure, a call of an unknown
    `vs.core/…` name is "unknown" (`f1-qverdict`), and unit 3's `eo-purity` reads a `:throw` label as impure.
  - Where C9's fused slice holds a reduce PAR wraps, its STEP is PAR's F: `par-rf` runs it on the engine's caller,
    outside every PAR unit, so its deopt passes through PAR's engine to the C9 unit that owns it.
  - Every other bail in the lowering is decided before the first element (the door chain, `-f1-take-test` /
    `-f1-lib`, `-f1-armr`'s int test, the `prog-h-kv-map?` arm, "lib") or goes on from where it is (`-f1-arm2`'s
    element that is no int hands i and the accumulator to the boxed loop; F5's continuation). C9's own rerun starts
    from an immutable INIT with persistent combiners: C9 takes no `conj!` and no user F (`f6-c9-sym-code`).
  - The first wave's readings do not widen the set: `own` narrows it (an into has a builder of its own in each arm);
    `every?` is a literal F that mentions `reduced`, and the count readings a number INIT in place
    (`pl-par-refuses?`, `seq-init`); a site with the gen cursor is never split; `pl-transduce-lit` hands PAR the
    same F and INIT the transduce handed it before, as a reduce.
  - Pinned, parked: `u5_stops_test.vs` a-written-transient-accumulator-answers-its-unfused-twin (five written
    transient reductions on both sides of 4,095, and a stage that holds a fold of its own).
- **Seen by reading in the same place, not fixed, not measured.** The split's exception order is a slice's, not an
  element's: a unit's exception is rethrown when F has been applied to whole slices before it and to no element of
  its own slice. A stage that throws without `throw` in its row (a division by zero under `quot`: unit 3's rows and
  F1's purity both read it silent) is a PAR stage; with an F that writes outside the fold, or a transient the
  author keeps and reads after a `catch`, the elements of the failing slice before the failing one are missing
  where the sequential loop had them. PAR's judgment stays `f1-step-pure?` (step 2's note); a rule for it (F's row
  within `#{:alloc :read-cell}`, or the owned sink) changes which sites split, which the operator's 2026-12-11
  ruling puts behind a measurement on a pair (`test/perf/pipelines/par_stop_bench.vs` is the instrument of the
  nearest policy).
- **The first wave's readings, each against what it must keep.** L: laziness the program can observe (an infinite or
  side-effecting source, a take that must stop the source). R: reduced / early termination. A: a reducing fn's
  arities. C: a chunked source. M: metadata. N: nil and the empty result.
  - `f1-sink`, `(every? P C)`. L, C: C is a lazy chain (`f1-chain-arg?`), a chunked context, so the site passes
    `f1-site0`'s rows gate (`pl-legal`); an impure stage leaves the form as written (readers s34). R: the loop
    leaves at the first false with `(reduced false)`, an `:exit :tag`; the split never takes it
    (`pl-par-refuses?`). **Not kept as written by the first wave, fixed here:** under rule 3 a stage that throws
    on an element past the stop, inside the same chunk, throws in Clojure and never ran fused — see the next
    point. A: the walk's own two-parameter literal. M: none (a boolean). N: `true` for an empty chain, `true` /
    `false` whatever P answers; P is bound before C when it is a call (Clojure's argument order).
  - `pl-sink-source`, `(count (sequence XF X))`. L, C: the view site's gate (`f1-view-site`: the rows' rule for a
    sequence). R: none (a count reads everything); a take in XF is the loop's counter. **The named leftover of step
    3 ("a stage in front of such a take that THROWS on the first element") was reachable through this reading and
    is closed by the same fix:** a take stage with a throwing stage is no longer rule 3's. A: the walk's literal.
    M: none. N: 0 for an empty view.
  - `pl-sink-source`, the mapv / filterv nest (reached since `f1-has?`'s trigger). L: mapv and filterv are eager;
    the nest ran the inner fn over every element before the outer saw one, so both rows must be silent (rule 2
    alone) and both fns plain (`pl-plain-fn?`). R, A: none. C: an element context once it is an into. M: a fresh
    vector either way. N: `[]` for nil or an empty source, in both.
  - `pl-rf-clause` / `pl-transduce-lit`. L: an element context in Clojure too; INIT is reached before XF, so every
    stage slot must be a symbol, a keyword, a fn literal or a number. R: `reduce` unwraps a reduced answer and the
    one-arity is applied to the value, as `transduce` does; a take in XF goes through `f1-view-site`'s
    `pl-take-open` (a count that is no literal above 0 leaves the form the transduce site it was: readers s45). A:
    exactly one clause of two parameters and one of one, neither with `&`; a named literal, a lone params vector or
    any element that is no clause answers nil; a zero-arity clause is carried by neither half and is never called
    by a four-argument transduce. A clause's `recur` still targets its own arity. M: none. N: the completion gets
    INIT for an empty source, as in Clojure.
  - `par-emit`'s owned sink. Evaluating `(transient T)` at the engine's call or in the rerun, after the seed, is
    not observable: T is an empty literal with no metadata (`pl-into-target`). Both arms hand `persistent!` a
    builder. Order: the engine combines slices in source order (`prog-h-fold-site`).
  - `f1-has?`'s triggers fire the walk and decide nothing.
  - `zh-sp-f1-takes?`. The gen arm calls G as often as Clojure's Iterate does and builds no seq (`-f1-armg`); a
    take is the loop's counter, so an infinite `(iterate g x)` is read as far as the take says.
  - No first-wave definition was found with a wrong arity, a name that does not exist or a use before its
    definition.
- **Rule 3 is a whole-source rule. Written 2026-12-18, NOT BUILT, NOT TESTED** (`src/vs/analyzer.vs`:
  `pl-reads-all?`, new, with `(declare f1-nored-f pl-nored? pl-sink-f?)`; `pl-legal`, changed). Rule 3's reason, "the
  first exception thrown is the same element's in both orders", holds only when both orders read every element.
  `pl-legal` now gives rule 3 only where nothing can stop the pipeline: no `take` / `take-while` kind, and F nil
  (into's builder), a numeric reducer of core's (`pl-nored?` of `f1-nored-f`) or the walk's own counting fn
  (`pl-sink-f?` "inc"). Any other F with a throwing stage is refused `:impure-stage` and runs as written — what
  F1's purity gate did before the planner, where `throw` is impure. So `first`, `some`, `every?`, a written
  `(reduced …)`, a named F, a take and a take-while over a stage whose row holds `:throw` keep Clojure's chunk
  order. Rule 2 is untouched. The cost is fusion lost for a fn-literal or named F over a throwing stage, also where
  that F never stops: a row cannot prove it (a callee may hand back a reduced); unit 1's result type of F could.
  A stage that throws with no `:throw` in its row is outside this, as it is outside the rows.
  Pinned, parked: `u5_stops_test.vs` a-stop-over-a-throwing-stage-keeps-the-chunk-order.
- **Typed cursors for a let-bound local. Written 2026-12-18, NOT BUILT, NOT TESTED; no site is typed until unit 1's
  reader is called.** No existing reader answers the type of a local at a walk position (`ty-summary` a qualified
  var, `ty-slot-types` the last root's frame, `ty-infer-src` a whole source), so the code sits behind one call:
  - `pl-local-ty [nm init locals ns]` (`analyzer.vs`): the one call to replace. It answers nil, no type, and every
    reader then answers what it answered before. What it needs from unit 1: the type of ONE reader form in an
    environment — `init`, the local's INIT form as written, analyzed with `locals` (name strings, F1's
    over-approximated locals of that let) in scope and inferred — as the text `ty-read` reads (what `ty-summary`
    answers), nil for none; callable at the walk, before the root holding the form is inferred; no write to
    `ty-env`, `ty-frames` or `ty-order`.
  - The walk's records: `pl-lets` (an atom, as the explain state), `pl-lets-push`, `pl-lets-kill`, `pl-let-rec`,
    `pl-plain-let?`, `pl-lets-enter`, `pl-walk-kids` (now `f1-walk`'s walk of a form's children, both places);
    `f1-walk-top` clears the records. A binding `s INIT` of core's `let` is recorded when s is a plain symbol, no
    outer local has its name and the name is written once in the bindings vector; a record is dropped inside any
    form that binds its name again.
  - The readers: `pl-local-head`, `pl-vec-head?` (`:vec`, and `:tuple`, unit 1's type of a vector literal),
    `pl-map-head?` (`:map`, and `:named`, its type of a keyword-keyed map literal); `pl-cursor` answers `"vec"`;
    `pl-source-head` reads a local after a var, so `pl-source-counted?` says `:source-count` for one; `pl-ir` says
    `:cursor :vec` with `:counted :static`, keeps it under PAR, and says `:map-kv` for a local of a map's type
    under PAR too (the engine's go test passes for a vector or a line view alone, `prog-h-fold-counted?`).
  - Under PAR: `pl-alias-emit` (new) lowers the sequential site with the seed's temp carrying the seed's record;
    `par-emit` calls it.
  - The emitter (`src/vs/macros.vs` `auto-walk-fold`): cursor `"vec"` is arm 2 behind one `rt-indexed?` test and
    arm 3 behind that — no arm 1 helper, no range door, no map arm. §2.4 says arm 2 alone; the test stays until
    the reader has been measured, and with it a wrong record (a binder the over-approximated locals miss, such as
    `as->` under `->`) costs the seq walk and never an answer. The sized builder still asks `counted?`.
  - Not written: the `Range` value, `:str` and `:list` cursors of §2.4. Each is a new arm of the emitter over a
    kernel walk (`rt-range-parts`, `rt-reduce-str`, `rt-reduce-list`) that no row of §5 or test of §4 reads, and
    none can be checked without a pair.
  - Pinned, parked: `u5_stops_test.vs` a-let-bound-source-answers-its-unfused-twin (ten let-bound sources, six of
    them shadowed).
- **Existing definitions whose behavior changed.** `pl-legal` (above). `pl-ir`: a var whose summary is `:named` is
  now `:map-kv` where `:map` was (when the readers allow the arm; the arm itself is tested at run time).
  `f1-walk`, `f1-walk-top`, `pl-cursor`, `pl-source-head`, `par-emit`, `auto-walk-fold`: no change while
  `pl-local-ty` answers nil, by reading.
- **Found wrong in this spec.** §2.5 rule 3 did not say it is a whole-source rule (a sentence is added there).
  §2.4's `Vec a` row reads `:vec` off unit 1's `Vec`; unit 1 types a vector literal `:tuple` and a keyword-keyed
  map literal `:named` (`analyzer.vs` `ty-gen`, the "vector" and map arms), which the certificate test's c-vec and
  c-map need read as a vector and a map.
- **The parked tests, by reading.** "Meant to" says what the code is written to do; no row has been run.
  - `u5_stops_test.vs` (new; 3 deftests, gap ids TS-U5.1 and TS-U5.4). Its `threw?` rows and two written values are
    Clojure's by reading, and take the JVM re-check.
  - `u5_certificate_test.vs` the-ir-names-source-stages-and-sink: its `:vec`, `:source-count` and `:map-kv` rows
    are meant to turn once `pl-local-ty` calls unit 1's reader and that reader answers `:tuple` for `[1 2 3 4]`
    and `:named` for `{:a 1 :b 2}`. Until then they stay red.
  - `u5_readers_test.vs`, `u5_legality_test.vs`, `u5_early_exit_test.vs`, `u5_take_count_test.vs`: no row of them
    has a stage with `:throw` in its row under a stop, by reading, so the rule 3 change moves none.

### A `take` of no elements at the first stage reads nothing, 2026-12-18 (read from the code, NOT BUILT, NOT TESTED)

- **The difference.** Clojure's `take` transducer with a count of zero or less still receives one input before it
  answers reduced, so `(sequence (comp (take 0) …) src)` realizes the first element of `src`. The fused pipeline reads
  none when that `take` is stage 0: `pl-take-never` starts its scan at stage index 1.
- **Where it shows.** Only where realizing the first element can be seen: a lazy source whose first element has an
  effect, or one that throws. A vector or range source answers the same either way.
- **Older than wave 1 and untouched by it.** It is not fixed here. The pin that would show it is a `take 0` at stage 0
  over `(map boom0 v)` as the source, read against `no-fuse`; it is run with the pipelines' tests on the second build,
  and the fix (stage 0 joins `pl-take-never`'s scan only when the source is silent, else the plan is refused) is
  written against that measurement.

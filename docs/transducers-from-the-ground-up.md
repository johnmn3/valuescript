# Transducers from the ground up: research and scoping

Written 2026-11-05, 2:30 PM ET, on the committed pair at `e000a1ff8` (builder `d96a5aa51e72963b`, core
`d05c7d289148e479`), answering the operator's question of that day: _"maybe we'd have better memory management and
perf if we built VS into a CLJ using transducers from the ground up, and achieving laziness via some lipstick on
top? Research this vision and scope it out."_ This is a research and scoping record. It is not a lane, it mints no
prompt number and it opens no unit (root `CLAUDE.md` rules 14 and 17); §7 names the units it would take, each with
its done bar and its measurement, for the operator to open or not.

Every claim about this tree cites the line it was read from. Every number was measured here on 2026-11-05 between
1:52 and 2:42 PM ET by the three programs under `valuescript@ebbdac9e7:bench/xf/` (§4 has the commands); nothing is estimated.

Revised 2026-11-05, 6:56 PM ET, after three independent designs of the same core (memory-model-first,
contract-first, fold-first: the appendix
[`transducers-from-the-ground-up-designs.md`](transducers-from-the-ground-up-designs.md)) and an adversarial
verification pass over the revised text (six agents: a citation checker per claim cluster, a second skeptic on the
memory cluster, a completeness critic). §3.5's memory argument is rewritten on the measurements, its first two drafts
having attributed the lazy rows' retention to a mechanism the data refutes; §3.3's account of the hook's reach is
corrected; §3.2 names the second, unreachable lazy stack and the live async arms; §3.6, §6.1 and §7.1 are new; §5 and
§7 carry the convergent design, its units, its priced landings and its decisions, three of them closed by standing
rulings.

## 0. The answer

1. **What Rich Hickey said, verbatim** (A History of Clojure, HOPL IV 2020, §4.10, p. 71:34): _"I think transducers
   are a fundamental primitive that decouples critical logic from list/sequence processing and construction, and if I
   had Clojure to do all over I would put them at the bottom."_ And in his retrospective (§5, p. 71:36): _"I do wish I
   had thought of some things in a different order, especially transducers."_ The reason he gives for why they can be
   the bottom (§4.10): _"they are efficient, incremental, inline-able, allocation minimal etc, obviating the need for a
   sufficiently smart compiler, laziness and stream fusion."_

2. **VS today has both stacks, and the wrong one is on the bottom.** The sequence library is Clojure's lazy model
   (one slab frame, one atom and a CAS-realized state per lazy step; 32-wide chunk cells over finite sources), and the
   transducer stack is built on top of it: `transduce` and `sequence` first turn their source into lazy chunk cells
   and then push each cell's item through a staged engine one output at a time (`core.vs:7964-7975`, `14125-14136`).
   A second, unreachable lazy stack from VSv1 sits beside the live one in the same file (§3.2). The compiler
   separately rewrites every `->>` inside a top-level form of a user namespace into that transducer shape
   (`analyzer.vs:3804-3869`), checking the head names of the steps but not their purity (§5.5).

3. **Measured on this runtime, one thread** (§4): any two-stage pipeline over a million elements costs 9 to 14 µs
   and 1.2 to 2.1 KB of allocation per element against a 1 ns, zero-allocation loop floor; the lazy engine is today the
   faster of the two (10.8 µs vs 12.5 µs) but keeps four times as much memory after the call (199 vs 48 B per element,
   151 B of chain the measurement does not attribute, §3.5); the unchunked lazy generators (`iterate`, `take`,
   `lazy-seq` bodies) allocate 8.5 to 14.7 KB and keep 1.5 to 3.0 KB per element, and that is what exhausted the 2 GiB
   slab at a million elements; the compiler's default `->>` rewrite runs 2.2 times slower than the lazy chain it
   replaces when no mesh host is present; and a transducer written as a plain fn of a reducing fn, the form Rich's
   quote is about, costs 110 µs and 19.6 KB per element here through the library's argument-packing layers around it,
   nine times the time and twelve times the allocation of a built-in one. The other sources tell the same story (Table C): a
   map costs 11 to 19 KB per entry to reduce by any route because its entries are first copied into a vector of
   MapEntries; `(comp (map f) cat)`, Clojure's idiom, costs 38 KB per element against 4 KB for the `mapcat`
   descriptor; a finite `range` of up to 1,048,576 elements is an eager builder under a lazy carrier, so `reduce`
   walks it as chunk cells (6.9 µs per element against 1.8 over a vector, which is the cost of the reducing-fn call
   alone); and the JUXT buffering case reproduces (41 MB allocated to read one output of a `sequence` over `mapcat`).
   Early termination over a lazy 100,000,000-element range is free by either route.

4. **Recommendation: yes, with the order of work inverted from the question.** Put one reducible protocol at the
   bottom (every source reduces natively, one fixed-arity step protocol, `reduced` as a tag, not a map), make the
   sequence functions transducers plus contexts, and make the lazy seq a cached view over a cursor and a transducer run
   (the "lipstick": Clojure's own `sequence`, already in this tree as `prog-h-lzxf`). In this runtime the case is
   stronger than on the JVM, because there is no collector to make lazy cells cheap: every lazy step is a frame, every
   carrier an atom with three kernel-vector states, a loop iteration is a scope whose temporaries die at its close
   (`docs/memory-model.md`, L24), and the lazy rows keep three to ten times what the transducer path keeps after the
   call (§3.5). The first unit is not the lazy seq, though: it is a probe that attributes that retention, then the
   step protocol and the source cursor (§7 F0, U1, U2), because the engines' generic cost (calls, boxes, builders)
   dwarfs the model difference and a transducers-first core built on today's protocol would measure slower, not
   faster. And the view must store every slot it will drop through a counted write, which no frame store does today,
   so that dropping its head can free its chain (§5.4).

5. **Three independent designs agree** (the appendix): a fixed-arity step protocol with `reduced` as a tagged frame,
   native reduce per representation with cursors and unfolds, one view producer, a run-time fold engine, and the
   hook demoted. They differ on the view's blocks and on whether a plain `reduce` may ever split; §5 names both
   choices and §7 lists the decisions that are the operator's, with the three that standing rulings already answer
   closed.

6. **What this arc does not buy.** The 10 µs / 1.3 KB per element that every pipeline pays today is not the lazy
   model's; it is the reducing-fn call (1.9 µs and 224 B a call, measured), boxed numbers, and the builders. That is
   separate work with its own measurement, named in §6 so it is not charged to this arc or mistaken for its dividend.

## 1. The question and its sources

### 1.1 The operator's framing

The operator wrote [injest](https://github.com/johnmn3/injest), whose README (read 2026-11-05) states the position
this document argues with: opt-in `x>>` "either `sequence`s or parallel `fold`s the values flowing in the thread
through the transducers", `=>>` "leverages Clojure's parallel `fold` reducer in order to execute stateless transducers
over a Fork/Join pool" and steps the stateful ones; its measured gains on the JVM are "two to three times the speed
with basically the same code" single-threaded (8,275 ms → 2,913 ms over `(range 10000000)`) and up to "5 times faster
than `x>>` and 10 times faster than `->>`" in parallel on its author's box; a non-transducer form in the middle costs
"boxing" and in one measured case plain `->>` was faster; and it warns: "because transducers have different laziness
semantics, you can't be as liberal with your consumption, so test on live data".
The skepticism this expresses is that a default-lazy core plus opt-in transducification captures most of the win, so
the bottom-up version is not worth losing default laziness. §6 answers it on this runtime's numbers.

### 1.2 Rich Hickey, primary sources

- HOPL §3.3.2 "Seqs and Laziness" (p. 71:9-11): seqs replaced both the cons cell and iteration; _"Clojure is strict,
  so I decided to provide a lazy implementation of the seq interface to support these use cases, and to encourage its
  use pervasively so that all of the standard sequence library, and everything built upon it, would be capable of
  manipulating collections larger than memory, infinite sequences etc."_ On the cost: _"In 2009 I enhanced the compiler
  to aggressively null-out stack references to no-longer-used variables, thus ensuring the JVM understood they were
  available for incremental garbage collection, avoiding any memory explosion related to laziness. Fortunately it was
  never a promise or objective of this system that it be 'strictly' lazy, i.e. that it would calculate exactly one
  'next' item and only upon need. That weak promise enabled a later optimization that allowed for 'chunked' sequences
  that calculated up to 32 items at a time, substantially amortizing the overhead of thunking."_ The memory story of
  laziness on the JVM is the collector plus the compiler's locals clearing. VS has neither.
- HOPL §4.10 "2015, Clojure 1.7" (p. 71:33-34): the derivation of a transducer as "a fn of reducing fn -> reducing fn"
  by taking `conj` out of `map-left`; the "100 functions on NO data structure" Perlis tweak; the quote in §0.
- HOPL §5 (p. 71:36-37): _"I do wish I had thought of some things in a different order, especially transducers. I also
  wish I had thought of protocols sooner, so that more of Clojure's abstractions could have been built atop them rather
  than Java interfaces."_
- The Clojure reference page on transducers (clojure.org, read 2026-11-05) lists the twenty core functions with a
  transducer arity: map, cat, mapcat, filter, remove, take, take-while, take-nth, drop, drop-while, replace,
  partition-by, partition-all, keep, keep-indexed, map-indexed, distinct, interpose, dedupe, random-sample; and the
  three rules a transducible process keeps: stop supplying inputs after a reduced value, call completion exactly once,
  encapsulate the function returned by invoking a transducer. Of `sequence` it says "the resulting sequence elements
  are incrementally computed", which "differs from the equivalent operations on lazy sequences".

### 1.3 The community's attempts at the same question

- [Ask Clojure, "What would transducers-first Clojure look like?"](https://ask.clojure.org/index.php/11132/what-would-transducers-first-clojure-look-like)
  (Imre Kószó, 2021) quotes the HOPL sentence, asks for laziness to be opt-in "as impure features like STM and
  transients are", proposes xforms-style key-value transducers, multi-collection `map` inside a transducer and an
  `xform` argument for `run!`, `str/join`, `count`. Its one answer links Pixie; the asker notes Pixie "still seems to
  mirror Clojure's default lazy APIs".
- [Pixie's stdlib](https://github.com/pixie-lang/pixie/blob/master/pixie/stdlib.pxi) (read 2026-11-05) confirms that:
  `reduce` is the protocol `-reduce`, `range` is a deftype with `IReduce`, `into` with a transducer is `transduce`
  over a transient,
  `eduction`'s `-reduce` is `transduce`; but `map`, `filter` and `take`'s collection arities are `lazy-seq` and
  `sequence` is a lazy seq whose step calls `(xform conj)`. Transducer arities plus a protocol reduce, with the lazy
  seq still the default: Clojure's shape, not an inversion of it.
- The Hacker News thread on the transducers reference page (item 47823365, read 2026-11-05): eduction relays the
  paraphrase that Hickey "has said if he had thought of them near the beginning" he would have built the language
  around them; Veedrac frames the two models as "source driven, and drain driven" and notes Rust's iterators "are
  conceptually external iterators, but they actually do support internal iteration" through `try_fold`; kccqzy notes
  an eduction "reevaluates each item, so it's sacrificing time for less space".
- [cl-transducers](https://github.com/fosskers/cl-transducers) (Common Lisp, read 2026-11-05) carries the quote and a
  design with "nothing to do with lazy evaluation", infinite sources pulled on demand, `reduced` for termination, and an
  open problem: "A way to model the common `zip` function has not yet been found".

## 2. What "at the bottom" means mechanically

### 2.1 Clojure's layering today, and the inversion

In Clojure the bottom is `ISeq`: every collection answers `seq`, and the sequence library's collection arities are
written with `lazy-seq` over `first`/`rest`, chunked 32 at a time where the source allows. Transducers were added on
top in 1.7: the arity-one transducer, the contexts (`transduce`, `into`, `sequence`, `eduction`, channels), and
`reduce` dispatching to the collection's own `IReduceInit` where one exists. Laziness over a transducer is one class,
`clojure.lang.TransformerIterator` (source read 2026-11-05): the transducer is applied once to a reducing fn whose
two-arity appends each output to a buffer (`buffer = buffer.add(o)`) and returns the accumulator unchanged; `step()`
pulls one element from the source
`Iterator` and feeds it through (`iter = xf.invoke(null, sourceIter.next())`), drains the buffer one item at a time,
and on a reduced value or an exhausted source calls the completion arity once (`xf.invoke(null)`); multiple sources
are a `MultiIterator` that stops with the shortest and spreads each tuple over the step. `sequence` wraps that iterator
in a chunked iterator seq. The first implementation, `LazyTransformer`, was replaced by this one in the 1.7 alphas
under [CLJ-1669](https://clojure.atlassian.net/browse/CLJ-1669) (created 2015-03-04, resolution Completed) for the
reason its description gives: _"LazyTransformer does a lot of work to be a seq. Instead, switch to creating a
transforming iterator."_

"At the bottom" inverts the layering: `reduce` is the primitive every source implements natively (a vector walks its
leaves, a map its nodes, a range its arithmetic, a generator its unfold); the sequence functions are transducers plus
contexts; the lazy seq is a derived view, a cursor over a source feeding a transducer run into a chunk cache. Nothing
in the library is written with `first`/`rest` except the view itself.

### 2.2 What only a pull can do

Three things a push (internal) iteration cannot express, and so the view still needs a cursor protocol on sources:

- **Zip.** Strymonas ("Stream Fusion, to Completeness", Kiselyov et al., POPL 2017, read via arXiv 1612.06668): _"Where
  push streams stumble is the zipping of two streams"_; _"pull streams have the ability to process streams in parallel,
  enabling zip_with"_; the price: _"skipping elements (filtering) and nested streaming is more complex with pull
  streams"_. OCaml's `Iter` README: _"Control is not handed back to the caller before the whole iteration is over. This
  makes `zip` impossible to implement."_ cl-transducers has not solved it. Clojure's multi-collection `map` is the
  `MultiIterator`, a pull. VS's today is `prog-h-hof-lzmap2` / `prog-h-hof-lzmapn`, a cell walk (`core.vs:8022-8033`).
- **Take on a push stream** needs "some sort of a 'feedback' mechanism" (strymonas §3): that is `reduced`.
- **External iteration** (a consumer that interleaves several sources at its own pace): the view's `first`/`rest`.

So a transducers-first core has two source protocols, reduce for everything that pushes and a cursor for the view and
for multi-source steps; the inversion is in which one the library is written against.

### 2.3 Prior art, one line each

| system                                                                                                                   | where the loop lives                                                            | laziness                                | what it shows                                                                                                                        |
| ------------------------------------------------------------------------------------------------------------------------ | ------------------------------------------------------------------------------- | --------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------ |
| GHC foldr/build (Gill, Launchbury, Peyton Jones, FPCA 1993) and stream fusion (Coutts, Leshchinskiy, Stewart, ICFP 2007) | the compiler fuses producer/consumer pairs; lists stay lazy                     | the language's                          | "laziness as lipstick" over fused loops, done by the optimizer; stream fusion fuses zips and left folds the short-cut rule could not |
| strymonas (POPL 2017)                                                                                                    | staged; "no extra heap allocations in the main loop"; pull basis                | explicit                                | complete fusion needs staging; pull for zip, feedback for take                                                                       |
| Rust iterators                                                                                                           | pull, with `try_fold` as the internal fast path                                 | none (no caching)                       | the pull model can host a push fast path                                                                                             |
| OCaml `Iter` vs `Seq`                                                                                                    | push vs pull                                                                    | none                                    | push is faster and "will, if flambda permits, be totally removed at compile time"; pull "is more expressive"                         |
| Java 8 streams                                                                                                           | push                                                                            | none                                    | strymonas: "still much slower than hand-optimized loops for non-trivial pipelines"; no zip                                           |
| Clojure 1.7                                                                                                              | seq at the bottom; `IReduceInit` fast paths; `TransformerIterator`              | default, chunked 32                     | the layering this document inverts                                                                                                   |
| cgrand/xforms                                                                                                            | reductions as transducers (`x/reduce`, `x/into`, `x/count`, `x/by-key`, `kvrf`) | eductions                               | "pairs can be transformed without being allocated": the key-value step shape                                                         |
| Pixie                                                                                                                    | protocol `-reduce`, `IReduce` ranges, transducer arities                        | `lazy-seq` default                      | the same shape as Clojure's                                                                                                          |
| cl-transducers, SRFI-171                                                                                                 | push                                                                            | none; infinite sources pulled on demand | transducers as a library with no laziness at all; zip open                                                                           |
| core.async                                                                                                               | channels as transducible processes                                              | buffers                                 | Rich's own proof that the contexts are many and the transducers one                                                                  |

## 3. VS today, read from source

### 3.1 The lazy stack

- **The carrier.** `(lazy-seq body)` is `(lazy-seq* (fn* [] body))` (`macros.vs:712`). `lazy-seq*` builds a slab
  FRAME tagged `LZSQ` with three slots: a force closure, 0, and an atom holding the state `[0 thunk]`
  (`core.vs:1428-1434`). A named carrier adds a class-name slot (`1448-1455`). Realization is `lazy-force`
  (`1504-1521`): under an epoch pin, read the atom; `[2 v]` answers `v`; `[0 f]` is claimed by one compare-and-swap
  to `[1 tid f]`, the winner runs `f` (`lazy-run`, `1527-1531`) and publishes `[2 r]` by a second compare-and-swap
  (`lazy-cas!`, `1534-1538`); a loser spins, and a thread that meets its own claim throws `IllegalStateException`
  (`1517-1520`). The tally reads a carrier's slots 0 and 2 and a cell's slots 0 and 1 (`tally.vs:804-808`, the ranges
  of `tl_slots` half-open, `721-730`): a chunk cell's count slot and a named carrier's class slot are not edges. The
  file's own comment: _"every lazy-seq cell is an ephemeral atom of the runtime atom domain, its only write a swap of
  that atom"_ (`core.vs:1393-1400`; `docs/semantics.md:296`), and _"U4: a value realized inside a unit is held by the
  state the carrier's atom holds, not freed by the unit's toss"_ (`core.vs:1493`). `core.vs` carries a second carrier
  beside this one: VSv1's `vs-lazy-seq` / `cons-cell` nodes and the `vs-*` seq, combinator and generator family
  (`1857-3291`, 77 defns, five with a caller outside the block: `node-seq`, `vs-seq`, `vs-cons`, `vs-first`,
  `vs-next`) and its printer walk (`3458-3619`); no program row reaches the rest (§3.2, U6).
- **Cells.** A plain cell is a two-slot `CONS` frame (`lazy-cell`, `1437-1441`); a chunk cell carries a third slot,
  the cells left in its chunk (`prog-h-lzc`, `6992-6997`); a vector's chunked seq a fourth (`prog-h-lzcc`); a
  string's a fifth (`prog-h-lzccs`).
- **Chunked HOFs.** `map`, `filter`, `remove`, `keep`, `map-indexed`, `keep-indexed` are one engine, `prog-h-lzhof`
  (`7147-7180`): over a chunk cell it runs `f` on the whole chunk into a builder and emits the outputs as a run of
  chunk cells ending in a new carrier; over a plain cell one item a step; over a non-lazy source it reads the items
  by index through `prog-h-lzhofix` (`7118-7144`) over the `prog-h-lzst` record (`7109-7117`), 32 a step when the
  source is chunked and one when not (`prog-h-lzix`, `7060-7072`, is the cell view `prog-h-lzstep` builds for the
  other readers: `sequence`'s pull, `transduce`, the seq rows). The block comment at `6968-6990` states the contract: chunked
  sources realize 32 a step, unchunked ones (a list, a map, a set, a string, a `lazy-seq`, `(range)`, `iterate`,
  `repeat`, `cycle`, and `take`, `take-while`, `concat` over plain cells) one a step; a realized element is kept.
- **Generators.** `(range)`, `iterate`, `repeat`, `cycle` are carriers and cells (`9278-9305`); the comment at
  `9273-9277`: _"`(range)` and `iterate` realize one cell per element read, and nothing realized is reclaimed within a
  process (32,768 pages), so reading n elements holds n cells"_ (the file's claim; §4 measures 1.5 to 3.0 KB kept per
  element on this pair).
- **A finite `range` is a builder under a lazy carrier.** `(range a b s)` with Long bounds and step and up to
  1,048,576 elements is an eager builder of every element, wrapped in a `LongRange`-named carrier
  (`prog-h-coll-range`, `9194-9212`; any other number takes `num-range`, `9231-9247`, an uncapped eager builder under
  a `Range`-named carrier); past that it is lazy chunk cells of 32 (`prog-h-lzrange`, `9216-9224`). So `reduce` over
  `(range n)` takes the lazy arm (`7485-7500`) and walks the counted chunk cells `prog--seq` builds over the builder
  (`prog-h-seq-plain`, `5872-5879` → `prog-h-lzixc`, `7029-7043`), never arithmetic (Table C, reading 10).
- **`reduce`** over a lazy source walks the cells chunk-aware (`prog--reduce--3`, `7485-7500`, tuned by perf-1brc
  2026-10-25: "26 % of the vanilla 1BRC fold in seq + next"); over anything else it takes the item view and loops by
  index (`7501-7509`). The item view is `pitems` (`program_runtime.vs:19950-19976`): nil answers an empty vector, a
  seq kind itself, a set its seq; a delayed source is realized whole (`lzall`), a map becomes a fresh vector of
  MapEntries, a string its chars, a list is walked once into a builder (`lix`, `19982-19998`). `reduce-kv`
  (`prog--reduce-kv`, `9003-9017`) walks the MapEntry copy as a seq and takes each key and value with `nth`.
- **A third chunk representation** lives in the kernel for `runtime.wasm`'s importers: `lazy.vs` keeps an eager
  32-wide chunk (class 11, 2,112 B), a 128 B cursor and a 288 B chunked cons; its `chunked_cons_rest` allocates a new
  cursor and a new cons per element stepped. It is not on the program rows' path above, which use frames.

### 3.2 The transducer stack

- **Descriptors, not closures.** `(map f)` is `(prog-h-xf-face (rt-xf-new 1 f))` (`7663`); seventeen descriptor
  kinds, 1 to 9 and 11 to 18 (`7663-7675`, `8179-8188`: map, filter, remove, take, drop, keep, mapcat, take-while,
  drop-while, partition-all, map-indexed, take-nth, interpose, partition-by, dedupe, distinct, keep-indexed), and
  kind 10, a `comp` of descriptors flattened to a stage list (`prog-h-hof-comp`, `7684-7690`): eighteen kind numbers.
  Clojure's twenty are covered: `cat`, `halt-when`, `replace`, `random-sample` are fn transducers or `map`/`filter`
  (`14175-14202`, `13836`, `13905`).
- **The staged engine.** A run prepares five slots per stage in a builder (`prog-h-hof-xfprep`, `7713-7726`: kind,
  arg, state, a count as two halves below 4096 "so a count crosses the state store as two small numbers — no box") and
  pushes one item through the stages by kind (`prog-h-hof-xfpush`, `7734-7801`), outputs into a builder `out`.
- **`sequence/2`** (`7997-8005`): the run is fed through `prog-h-lzxfpull` (`7964-7973`) until one output is
  buffered, and each realization hands out the next 32 outputs as chunk cells (`prog-h-lzxf`, `7977-7993`): Clojure's
  `TransformerIterator` plus chunked seq, in this tree. The pull steps the source with `prog-h-lzstep` (`7075-7082`),
  which for a non-lazy source builds cells over the item view (`prog-h-lzix`, `7060-7072`): chunk cells of up to 32
  for a vector or a builder, one plain cell a step for a list, a map, a set or a string (`prog-h-lzchunked?`,
  `7040-7041`). The run's `out` builder is captured in `st` and read at `j`, `j + 32`, … and never trimmed
  (`7977-7993`, `8004`), so a `sequence` whose tail is alive holds every output since its head.
- **`transduce/4`** with a descriptor (`14141-14149` → `prog-h-xf-transduce`, `14125-14136`) is the same pull, one
  output at a time (`want` = `j+1`), each output reduced through `f`; with a fn transducer it calls `(xf f)` and
  reduces through `prog-h-rf-reduce` (`14114-14123`). So `transduce` over a vector first materializes the vector's
  items as lazy chunk cells, then pushes them: the transducer path runs on top of the lazy one.
- **`into/3`** with a descriptor (`8006-8018`) runs the whole transduction into a builder (`prog-h-hof-xfrun`,
  `7850-7856`, walking a non-lazy source by index) and then `conj`s each output into the target persistently, one
  path copy per element; with a fn transducer it is `(transduce xf conj to from)`.
- **`eduction`** (`14203-14216`) has two semantics in one row: with a descriptor it is `prog--sequence--2`, a cached
  lazy seq; with a fn transducer it is `(prog--seq (prog--transduce--4 xf (prog-h-conj-rf) (rt-vec0) c))` (`14215`),
  eager, so `(eduction cat (repeat [1]))` never returns. Clojure's `Eduction` re-runs its transformation on every
  reduce and is lazy as a seq. A divergence to decide one way or the other (§7, decision a).
- **The fn-transducer protocol.** The library's fn transducers and reducing fns (`cat` `14176`, `halt-when`
  `14185-14201`, `completing` `14158`, `prog-h-conj-rf` `14152`, the descriptor's callable face `7872`) are `rt-vfn`
  objects: each call packs its arguments as a seq `xs` (`fobj_call` allocates a builder and pushes each argument,
  `program_runtime.vs:22560-22571`; `vfn_acc` packs the rest as a builder SEQ, `22308-22333`), and the body counts
  them (`prog-h-rf-n` is `prog-h-count-any`, `14109`) and reads them with `prog--first` / `prog--next` (`14110-14111`).
  A user-written transducer's own reducing fn `(fn ([] …) ([a] …) ([a x] …))` is a multi-arity `'afn '` object, called
  through `afn_pick` with no packing (`22574-22575`, `22363-22379`); it meets the packing through the library layers
  around it. `cat` walks each input through `seq`/`first`/`next` (`prog-h-cat-step`, `14169-14174`). `comp` of a
  descriptor with a fn transducer falls to `prog-h-hof-compfn` (`7682-7683`), an `rt-vfn` that applies `g` through
  `prog-h-hof-apply` over the packed arg seq and `f` to its value by a direct `rt-call1`, so `(comp (map f) cat)` runs
  the descriptor's face and `cat` both through the pack (Table C, reading 12). The `mapcat` descriptor's stage,
  `prog-h-hof-xfcat` (`7802-7810`), pushes every item of an expansion through the stages after it regardless of the
  pull's quota (reading 13).
- **`reduced`** is a two-entry map `{:vs-type "clojure.lang.Reduced" :val x}` (`7538`), and every reduce step asks
  `prog-h-reduced?` (`7531-7537`), a map probe with a count and a `get` whenever the accumulator is a map. The tally
  reads no `Reduced` kind: a FORM-marked frame of a typekey `tl_value_form` does not list (`tally.vs:580-590`) is walked
  as a raw frame with its slots held but is never freed (`tl_freeable`, `639-688`; `884-891`), so a tagged `reduced`
  needs one tally row (§5.1).
- **The second stack.** Beside the rows above, `core.vs` keeps VSv1's `vs-*` family, `vs-map`, `vs-filter`, `vs-take`,
  `vs-drop`, `vs-concat`, `vs-interleave`, `vs-map-lazy`, `vs-filter-lazy`, `vs-doall` (`1857-3291`), with
  `make-async-iterator` and the `*-async` steps, `map-transducer`, `filter-transducer`, `take-transducer`,
  `drop-transducer` (`4480-4830`) and `vs-reduced` / `vs-isReduced` (`2482-2487`): a second lazy stack and a second
  transducer protocol with no caller (comment-stripped, `vs-map`, `vs-filter`, `vs-take`, `vs-drop` and `vs-concat`
  have 0 call sites), no `toolchain/core-set.tsv` row and no compiler emission; two of its rows keep `js/Array.of`
  counters (`4671-4687`) and one a `js-obj` marker. U6 deletes it by name. The live async context is the six
  `prog-h-*-async-wasm` rows (`4401-4453`) over `prog-h-aiter` (`4385`), reached from `map`, `filter`, `take`, `drop`,
  `take-while` and `drop-while` when the source is an async iterable (`7172`, `7175`, `6146`, `6155`, `7370`, `7372`),
  each its own recursion over VFuture continuations, not the staged engine.

### 3.3 The compiler's rewrite

The whole-program hook (`analyzer.vs:3804-3822`, L11 C3) replaces every top-level form of a user namespace that
holds a `->>` or `->` outside `quote` / `no-fuse` with `vs.macros/auto-walk-form` of it, once; the compiler's own
namespaces are never walked. `auto-walk-list` (`macros.vs:2886-2925`) turns `->>` into `auto-par>>` (inner positions
`auto>>`) and `->` into `auto>`. `expand-auto-par-thread-last` (`2831-2834`) applies the cost gate: a seed whose size
is known at compile time (a literal, `(range 10)`, `(take 5 …)`, `-estimate-seed-size` `2789-2810`) and below
`m-auto-par-min-size` (1024, `547-548`) takes the sequential shape; "null is contagious — conservative by design, so an
unknown size keeps the parallel shape". The shapes, read back from the committed builder on 2026-11-05 (the
`vs -e` probes in `valuescript@ebbdac9e7:bench/xf/xf_bench.vs`'s header):

```
(auto-explain (->> (range 10) (filter even?) (map inc) (reduce + 0)))
=> (reduce + 0 (sequence (comp (filter even?) (map inc)) (range 10)))

(macroexpand-1 '(auto-par>> (range n) (filter even?) (map inc) (reduce + 0)))
=> (reduce + 0 (apply concat (pmap-sync (fn [chunk__par] (clojure.core/vec (sequence (comp (filter even?) (map inc)) chunk__par)))
                                        (partition-all 1024 (range n)))))

(macroexpand-1 '(=>> (range n) (filter even?) (map inc) (take 5)))
=> (apply concat (pmap-sync (fn [chunk__par] (clojure.core/vec (sequence (comp (filter even?) (map inc) (take 5)) chunk__par)))
                            (partition-all 1024 (range n))))
```

The par-safe set is map, filter, remove, keep, mapcat, cat, random-sample, replace (`2654-2664`); distinct, dedupe
and take after a par-safe prefix take VSv1's split-merge (`2712-2747`); any other stateful step fuses sequentially;
`=>>` keeps its per-chunk `take` deliberately (`docs/semantics.md:568-571`). The roster of transducible heads is
`is-transducible?` (`4072-4088`). A pipeline written as nested calls with no `->>` or `->`, `(reduce + (filter odd?
(map inc xs)))`, is not rewritten: the phase-3 nested-call unwinder "is not ported" (`2843-2844`; pinned by
`test/vs/auto_par_fuse_test.vs:43-51`). A `->>` anywhere inside a walked top-level form is: the walker enters `defn`
bodies, `def` inits, `fn` bodies, `let` / `loop` / `binding` values and bodies, `for` and `doseq`, and rebuilds every
other list with walked elements (`2921-2923`, `2931-3009`), keeping the parallel shape except under a `dotimes` body
(`2995`); only `quote`, `syntax-quote` and `no-fuse` subtrees are left alone. The hook's code runs
`analyzer.vs:3804-3869`, with its arm in `vs-analyze` at `3881-3882`. The parallel path classifies by head
name only: no purity read occurs anywhere in `2600-2940`, though `purity-infer` exists (`3951-4025`), so the D1
contract of `docs/auto-par-fuse/README.md` §2 is not what the restored hook enforces (§5.5). A run-time classifier
already exists beside it: `par-xf-apply` (`core.vs:19651-19667`) answers `(sequence xf coll)` and dispatches per
1024-chunk only when every stage is a stateless descriptor. The ruling the hook's restoration sits under is quoted
in §5.5.

### 3.4 The parallel substrate

`thread.vs:1-40`: the mechanism is E3, an in-module chunked fold; wasi-threads executes on the pinned wasmtime 45 but is
"a HARD ERROR from wasmtime 47.0.0", and shared-everything-threads' `thread.spawn_ref` "does not parse in wasmtime 45",
so the stock `wasmtime` CLI runs one thread. Worker dispatch exists only under a mesh host (`run.py --host wasmtime`,
Python over the published `wasmtime` package, or `toolchain/wasm-threads/mesh.mjs` on Node; L06). `pmap` is semi-lazy over
1024-chunks with `(+ 2 W)` chunk futures in flight (`docs/semantics.md:560-566`); `pmap-sync` falls back to a serial
engine hostless. eve's own thread library names the same vocabulary, `fold` and `=>>`, "written once over each host's
threads" (`/home/user/eve/README.md`).

The dividend was not measured here. `scripts/check-scaling` holds the mesh to wall(serial) / wall(4 workers) ≥ 1.6
on `test/perf/scaling_fold.vs` (its header records 1.91 to 2.07 on the chainL pair, this box's class, 2026-10-25),
but `toolchain/wasm-threads/transform.py` needs `wasm2wat` (wabt 1.0.39), which this box lacks, and the Python mesh host needs
the `wasmtime` package, also absent; only the Node host (`toolchain/wasm-threads/mesh.mjs`, node v22.23.4) is present. The
serial side ran: `scaling_fold.vs` at 100,000 rows folds in 5.3 to 5.5 s here (three runs, 5:44 PM ET), checksum
20003035 each time. The 4-worker figure is U4's first measurement (§7), on a box with wabt.

### 3.5 How the memory model sees the two

`docs/memory-model.md` (THE TALLY, L24): every fn body and loop iteration opens a scope and closes it with its value;
_"a form's intermediates live exactly as long as the form"_; a block whose count reaches zero is queued and freed by
the epoch-gated flush; _"a let binding and a call's argument take no hold (the scope keeps them)"_ (the L24 row at
`281`), and the scope's keep is a hold (`tally.vs:2053-2058`; `tally_scope_close`, `2296-2306`).

What the laps measure, read after each call's scope has closed (the lap follows the return, `xf_bench.vs:75-77`):
the transducer rows keep 48 B per element over a range and 16 over a vector, the same as `filterv-mapv` and `into`,
which build no cells at all; the lazy rows keep 151 B per element more in both tables (199 against 48; 167 against
16); `sequence` keeps 101, the `out` builder it never trims (§3.2); the unchunked generators and a user `lazy-seq`
keep 1.5 to 3.0 KB per element; and `hold-head` keeps exactly what `lazy-nested` keeps, so holding the head across
two walks adds nothing after the call. What the code shows: the cells and carriers are FORM frames whose slot
stores take no hold (`frame-set-slot-offset`, `core.vs:1428-1441`, `6992-7023`; _"in-place frame stores are
invisible"_, `docs/memory-model.md:219-222`); the tally reads a carrier's slots 0 and 2 and a cell's slots 0 and 1
when it walks a held block (`tally.vs:804-808`, the ranges of `tl_slots` half-open, `721-730`); a realization's
compare-and-swap holds the state that holds the chunk's cells (`core.vs:1491-1493`; `tally.vs:35`); and `transduce`
walks the very same frames, built by the same constructors through the same pull (`prog-h-lzstep` →
`prog-h-lzix` → `prog-h-lzchunk` / `lazy-seq*`, §3.2), and keeps none of them. So the 151 B per element is not
"uncounted frames the carry guard keeps for the run", which this section claimed in its first two drafts: it is a
difference between walkers over the same blocks, the lazy HOF chain's readers (`prog--reduce--3`'s lazy arm,
`count`, `vec`, a user `next` loop) against the pull's, and the measurement does not attribute it. The attribution
is the first probe of §7 (F0): a `vs.memstat` lap by size class over `lazy-nested` against `transduce`, and over
`iterate-take-lazy`, on the dev image, before any unit's bar is set against today's kept numbers.

What stands without the attribution. A transducer pipeline is one loop whose per-iteration temporaries are logged
by the iteration's scope and freed at its close, with the stage record, the accumulator and the output as its only
long-lived blocks. A lazy pipeline mints a carrier (a frame, an atom, three kernel-vector states, two closures) per
chunk or, unchunked, per element, and publishes every realized value into an atom state that holds it (the
tiebreak's chain: the held head's carrier holds its atom block, the atom's slot holds `[2 cells]`, each cell's publish
holds the next carrier), so the chain lives as long as its head is held; and the head of a seq handed to a reducing
call is held by the caller's scope until that scope closes. VS has a last-use free (L21 / EM7,
`analyzer.vs:10217-10244`: _"Clojure's locals clearing, made a free"_), but it reaches a fresh `let` binding whose later
uses are reads, not _"an argument to any other fn"_ (`10243-10244`), so `(reduce + 0 (take n (lz-nats 0)))` keeps its
chain for the call whatever the library does: decision (e). Table C's 3.0 KB kept per element is not that hold (it
is read after the scope closed and equals `iterate-take-lazy`'s to 32 B): it is the carrier's own cost, the one
U1b and U2 price down. On the JVM both chains are garbage the moment the walk passes them, and the 2009 locals
clearing (§1.2) is what makes that true for a held argument; here neither holds, and that is the asymmetry this
document rests on.

### 3.6 Who else uses the lazy library

The compiler does not. Over the twelve corpus files other than `core.vs` (`reader.vs`, `ir.vs`, `analyzer_scope.vs`,
`macros.vs`, `analyzer.vs`, `jit_wasm.vs`, `compiler_utils.vs`, `src/vs/jit/{wasm_numtype,wasm_builder,runtime_abi}.vs`,
`src/vs/wasm/{backend,encode}.vs`), a comment-stripped search for a call of `map`, `filter`, `remove`, `keep`, `mapcat`,
`lazy-seq`, `take`, `drop`, `iterate`, `concat`, `interleave`, `partition`, `partition-all`, `for`, `doseq`, `reduce`,
`transduce`, `into`, `sequence`, `eduction`, `some` or `every?` finds nine lines, all docstrings (`analyzer.vs:8803`;
`compiler_utils.vs:101-125`, the `form-*` helpers whose docstrings name the sequence function each stands for;
`src/vs/wasm/backend.vs:617`). The compiler's own `count`, `first`, `nth`, `get`, `conj`, `assoc` and `seq` lower to the seven
w3 intrinsics (`jit_wasm.vs:1079-1087`). What the compiler does emit is the lazy vocabulary for user code: `lazy-cat`
expands to `lazy-seq` (`macros.vs:723`), `for` to `chunked-seq?`, `chunk-cons`, `chunk` and `lazy-seq`
(`1560-1590`), `pmap` to `thread-pmap` (`2463`). So the lazy block can be rebuilt under the by-form build as long as
each form compiles and those expansions keep their answers; the self-hosting proof does not ride on laziness.

The toolchain programs do use it: comment-stripped over `toolchain/*.vs` and `src/vs/toolchain/*.vs`, `map`
179 times, `filter` 109, `reduce` 98, `into` 69, `doseq` 53, `lazy-seq` 2. They are compiled and run by every landing
(`docs/procedure.md` §3), so they are the consumers a change to the lazy library meets first. Veil (46 files, 13,557
lines) uses `for` 14 times, `into` 17, `reduce` 11, `map` 9, `filter` 7, `some` 7, `concat` 3, `take` 1 and no
unbounded generator; its render loops are `for` over a finite range (`src/edit/src/veil/app/app.vs:420-440`), so Veil
consumes the chunk API through the `for` expansion and nothing else of the lazy stack. The REPL's own sources use
none (`src/repl/repl.vs`, `src/repl/nrepl.vs`: 0 `lazy-seq`); what the REPL pins is the printer's `seq` / `first` / `next`
walk under the byte budget (`src/vs/repl/print.vs:68-73`; `src/repl/OUTPUT-CONTROL.md:11-13`, `116-117`: `(range)` under
64 KB realizes about 12,775 elements) and the evaluator's binding of `lazy-seq*` (`src/vs/repl/session.vs:396-399`),
with `src/repl/test/{lazy,print,output}_test.vs` as the pins.

Two more consumers matter. The `vs.host` bridge refuses lazy seqs in its read and await loops by a measured rule:
_"No lazy seq inside the read and await loops: a seq over a vector made inside a loop's iteration (`seq`, `keep`)
outlives the request's unit — two 576-byte blocks an await, MEASURED on the Durable Object host 2026-10-26"_
(`src/vs/host.vs:97-99`), pinned by `test/vs/lazy_seq_in_loop_unit_test.vs` (green since 2026-12-08, moved from `test/xfail/vs-temporaries/`); that pin is the view's
memory bar in §7. And a second lazy HOF library, `src/vs/cljs/seq.vs` (`map`, `filter`, `remove`, `keep`, `concat`,
`mapcat`, `map-indexed`, `take-while`, `drop-while` as one-carrier-per-element `lazy-seq` bodies), is what the
analyzer gives ClojureScript namespaces; its named consumer is test.check's rose trees: _"eager, building one ran the
slab out of memory; lazy, its suite passes"_ (`cljs/seq.vs:1-6`). It is the shape Table A prices at 8.5 to 14.7 KB
allocated per element, and U3 rewrites it as views. The tests: 620 `_test.vs` files, the sixteen that name
`lazy-seq` listed in §7.1.

## 4. Measurements

Box: 4 cores, 15 GB, Linux 6.18, wasmtime 45.0.1 (fetched to the scratchpad; `WASMTIME_BIN` names it), the committed
pair at `e000a1ff8`. One thread (no mesh host). Each row is one call of a fn (so L24's scope applies) measured by
`System/nanoTime` and a `vs.memstat` lap over the call: bytes allocated, bytes freed by the time the lap is read, kept
= allocated − freed. One run each, 2026-11-05 2:01-2:42 PM ET; no repetition, so read ratios, not the third digit
(the vector rows of `xf_bench3.vs` were run twice, 2:34 and 2:38 PM ET, and agreed within 4 %).

```
vs compile valuescript@ebbdac9e7:bench/xf/xf_bench.vs  -o xf_bench.wasm   # 8.9 s warm
vs compile valuescript@ebbdac9e7:bench/xf/xf_bench2.vs -o xf_bench2.wasm  # 7.1 s warm
vs compile valuescript@ebbdac9e7:bench/xf/xf_bench3.vs -o xf_bench3.wasm  # 9.9 s warm
wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/ xf_bench.wasm
```

The pipeline under test sums `(inc x)` over the even `x` below n (all sum variants must answer the same number, and
did); the count variants answer n/2.

### 4.1 Table A: `xf_bench.vs`, per element at n = 1,000,000 (the generators at 100,000)

| variant                      | the form                                                                         | ns/elem | alloc B/elem | kept B/elem |
| ---------------------------- | -------------------------------------------------------------------------------- | ------: | -----------: | ----------: |
| loop                         | `(loop [i 0 acc 0] …)`                                                           |       1 |            0 |           0 |
| transduce                    | `(transduce (comp (filter even?) (map inc)) + 0 (range n))`                      |  12,534 |        1,680 |          48 |
| into-xf                      | `(count (into [] (comp …) (range n)))`                                           |   9,238 |        2,108 |          48 |
| filterv-mapv                 | `(count (mapv inc (filterv even? (range n))))`                                   |   3,186 |          747 |          48 |
| eduction                     | `(reduce + 0 (eduction (filter even?) (map inc) (range n)))`                     |  13,649 |        1,707 |         101 |
| sequence                     | `(reduce + 0 (sequence (comp …) (range n)))`                                     |  13,349 |        1,707 |         101 |
| thread-last                  | `(->> (range n) (filter even?) (map inc) (reduce + 0))`, as the hook rewrites it |  23,942 |        3,196 |         111 |
| thread-last-nofuse           | the same under `(no-fuse …)`                                                     |  10,880 |        1,335 |         199 |
| lazy-nested                  | `(reduce + 0 (map inc (filter even? (range n))))`                                |  10,797 |        1,335 |         199 |
| seq-walk                     | `(loop [s (seq (map inc (range n))) …] (next s))`                                |   9,646 |        1,257 |         171 |
| vec-lazy                     | `(count (vec (map inc (filter even? (range n)))))`                               |  10,057 |        1,505 |         199 |
| hold-head                    | `(let [s (map inc (filter even? (range n)))] (+ (reduce + 0 s) (reduce + 0 s)))` |  11,841 |        1,434 |         199 |
| iterate-take-xf (n = 100k)   | `(transduce (take n) + 0 (iterate inc 0))`                                       |  53,410 |        8,500 |       1,493 |
| iterate-take-lazy (n = 100k) | `(reduce + 0 (take n (iterate inc 0)))`                                          |  87,670 |       14,680 |       2,955 |

The 10k and 100k rows scale linearly with these (the raw `ROW` lines are in the program's header). At n = 1,000,000
the run died in the `iterate-take-xf` row: `out of memory: no memory left in the slab, building an atom`, with 24,049
pages (1.5 GB) already claimed by the earlier rows' kept blocks.

### 4.2 Table B: `xf_bench2.vs`, isolating the costs, per element at n = 1,000,000

| variant           | the form                                                                                             | ns/elem | alloc B/elem | kept B/elem |
| ----------------- | ---------------------------------------------------------------------------------------------------- | ------: | -----------: | ----------: |
| loop-fnval        | the loop, `+` called through a local fn value (500k calls)                                           |     934 |          112 |           0 |
| reduce-range      | `(reduce + 0 (range n))`                                                                             |   6,947 |          805 |         139 |
| reduce-eager-vec  | `(reduce + 0 (mapv inc (filterv even? (range n))))`                                                  |   5,085 |          827 |          48 |
| count-sequence    | `(count (sequence (comp …) (range n)))`                                                              |  13,613 |        1,625 |         101 |
| count-lazy        | `(count (map inc (filter even? (range n))))`                                                         |  10,444 |        1,251 |         199 |
| transduce-fn      | `transduce` with `(fn ([a] a) ([a x] (+ a x)))` as the reducing fn                                   |  16,708 |        3,664 |          48 |
| into-transient    | `(persistent! (transduce (comp …) conj! (transient []) (range n)))`                                  |  12,813 |        1,998 |          48 |
| transduce-user-xf | `(filter even?)` composed with a user `(fn [rf] (fn ([] (rf)) ([a] (rf a)) ([a x] (rf a (inc x)))))` | 110,653 |       19,620 |         147 |

### 4.3 Table C: `xf_bench3.vs`, the other sources and shapes, per element

`v` is `(vec (range n))`, `m` a 100,000-entry map `(into {} (map (fn [i] [i i])) (range n))`, `s` a 100,000-char string;
`xf` is `(comp (filter even?) (map inc))`; `lz-nats` is `(defn lz-nats [i] (lazy-seq (cons i (lz-nats (inc i)))))`.

| variant                                                    | the form                                                                                                                               |          n |                                    ns/elem | alloc B/elem | kept B/elem |
| ---------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------- | ---------: | -----------------------------------------: | -----------: | ----------: |
| vec-reduce-plain                                           | `(reduce + 0 v)`                                                                                                                       |         1M |                                      1,799 |          160 |           0 |
| vec-lazy                                                   | `(reduce + 0 (map inc (filter even? v)))`                                                                                              |         1M |                                      9,873 |        1,175 |         167 |
| vec-transduce                                              | `(transduce xf + 0 v)`                                                                                                                 |         1M |                                     12,003 |        1,521 |          16 |
| vec-into-xf                                                | `(count (into [] xf v))`                                                                                                               |         1M |                                      7,764 |        1,948 |          16 |
| vec-sequence-twice                                         | `(let [s (sequence xf v)] (+ (reduce + 0 s) (reduce + 0 s)))`                                                                          |         1M |                                     13,392 |        1,637 |          70 |
| mapcat-xf                                                  | `(transduce (mapcat (fn [i] [i i])) + 0 (range n))`                                                                                    |         1M |                                     22,032 |        4,097 |          32 |
| mapcat-lazy                                                | `(reduce + 0 (mapcat (fn [i] [i i]) (range n)))`                                                                                       |       100k |                                    137,100 |       25,698 |       3,073 |
| cat-xf                                                     | `(transduce (comp (map (fn [i] [i i])) cat) + 0 (range n))`                                                                            |       100k |                                    242,980 |       38,132 |       1,215 |
| partition-all-lazy                                         | `(reduce + 0 (map count (partition-all 32 (range n))))`                                                                                |         1M |                                     11,457 |        1,661 |         132 |
| partition-all-xf                                           | `(transduce (comp (partition-all 32) (map count)) + 0 (range n))`                                                                      |         1M |                                     10,298 |        1,481 |          42 |
| map-reduce-kv                                              | `(reduce-kv (fn [a k x] (+ a x)) 0 m)`                                                                                                 |       100k |                                     73,780 |       13,722 |       1,616 |
| map-reduce-entries                                         | `(reduce (fn [a e] (+ a (nth e 1))) 0 m)`                                                                                              |       100k |                                     23,220 |       11,032 |           0 |
| map-transduce-vals                                         | `(transduce (map (fn [e] (nth e 1))) + 0 m)`                                                                                           |       100k |                                     63,550 |       18,193 |           1 |
| map-lazy-vals                                              | `(reduce + 0 (map (fn [e] (nth e 1)) m))`                                                                                              |       100k |                                     73,030 |       18,889 |       1,462 |
| str-lazy-count                                             | `(count (filter (fn [c] (= c \a)) s))`                                                                                                 |       100k |                                     41,310 |        7,362 |       1,462 |
| str-transduce-count                                        | `(transduce (filter …) (completing (fn [a _] (inc a))) 0 s)`                                                                           |       100k |                                    140,900 |       21,444 |          31 |
| lz-nats-take-reduce                                        | `(reduce + 0 (take n (lz-nats 0)))`                                                                                                    |       100k |                                     77,440 |       15,000 |       2,955 |
| take10-lazy, take10-xf, first-filter-lazy, first-filter-xf | `(take 10 …)` / `(transduce (take 10) …)` / `(first (filter …))` / `(transduce (comp (filter …) (take 1)) …)` over `(range 100000000)` |       100M | 0 ms each, 34 to 108 KB allocated in total |              |             |
| juxt-first-sequence-mapcat                                 | `(first (sequence (mapcat (fn [_] (range 100000))) [1 2 3]))`                                                                          | one output |     304 ms; 41.0 MB allocated; 3.1 MB kept |              |             |
| juxt-first-lazy-mapcat                                     | `(first (mapcat (fn [_] (range 100000)) [1 2 3]))`                                                                                     | one output |     100 ms; 16.2 MB allocated; 3.9 MB kept |              |             |

### 4.4 What the numbers say

1. **The floor is native.** The unboxed loop runs a million iterations in 1 ms with no allocation (the rung). Every
   library pipeline is four orders of magnitude above it.
2. **The engines cost 9 to 14 µs and 1.2 to 2.1 KB per element, whichever model.** `count` of a `sequence` costs
   the same as reducing it (13.6 vs 13.3 µs), and `count` of the lazy chain the same as reducing that (10.4 vs 10.8),
   so the cost is the engines', not the reducing fn's. The lazy engine is the faster one on a finite chunked source
   today (10.8 vs 12.5 µs; 1,335 vs 1,680 B) because it is the one that received the tuning (`7484-7503`,
   perf-1brc) and because the transducer engine runs on top of it (§3.2): `transduce` pays the chunk cells and then
   the stage records, the output builder and one pull per output.
3. **Laziness keeps four times the memory over a range, ten over a vector.** After the call returns the lazy
   variants have 199 B per element not yet freed against 48 for `transduce` and `into` (Table C over a vector: 167
   against 16); the view (`sequence`) sits between at 101. The 48 B that every sum variant keeps over a range is the
   number box table ("every box made for an integer past 4,095 … costs ~32 bytes that are never reclaimed during the
   run", `valuescript@ebbdac9e7:bench/VS-PERF-HISTORY-2026-10.md`), not the pipeline's; the 151 B of chain above it is unattributed (§3.5).
4. **The unchunked lazy generators are the memory hog.** One lazy layer over `iterate` costs 8.5 KB allocated and
   1.5 KB kept per element (`iterate-take-xf`); a second lazy layer (`take`) brings it to 14.7 KB and 3.0 KB. That is
   the carrier: a frame, an atom, three kernel-vector states, two closures and a cell per element. It is what
   exhausted the slab at a million elements, and it is exactly the shape `(lazy-seq (cons x (f …)))` user code
   produces (reading 14).
5. **The default `->>` rewrite is a hostless pessimization.** With an unknown seed size the hook emits `partition-all
   1024` / `pmap-sync` / `vec` / `sequence` per chunk / `apply concat` (§3.3); on one thread that is 24 µs and 3.2 KB
   per element, 2.2 times the lazy chain it replaced (`thread-last-nofuse`) and 1.9 times `transduce`. The cost gate
   cannot see `(range n)`; the decision is taken at macroexpand time from a seed estimate when it belongs at run time
   with the source's count and `available-processors` in hand.
6. **`into` copies a path per element.** `into-xf` allocates 2.1 KB per element because the output builder is drained
   by persistent `conj` (`8012-8017`); `into-transient` is no better (2.0 KB) because `transduce`'s pull then dominates.
7. **The reducing fn is cheap; its protocol is not.** A fn-value call is 1.9 µs and 224 B (`loop-fnval`: 934 ms and
   112 MB over 500,000 calls). A multi-arity fn as the reducing fn more than doubles `transduce`'s allocation (3,664 vs
   1,680 B). A user transducer, the plain fn-of-rf of Rich's derivation, is 110 µs and 19.6 KB per element through
   `rt-vfn` (`14109-14111`): nine times the time and twelve times the allocation of a descriptor. Transducers cannot be
   the bottom of this runtime on that protocol.
8. **The view is cheap lipstick, and today's keeps too much.** `sequence` over `transduce` costs +6 to +9 % time
   and keeps 101 vs 48 B per element. That extra is not a chunk cache: the run's `out` builder is captured for the
   seq's life and never trimmed (`7977-7996`, `8004`), so every output since the head stays while any tail carrier
   is alive. `eduction` with a descriptor is the same row. A `sequence` walked twice with its head held costs 13.4 µs
   per element for both walks over a vector (Table C): the cache serves the second walk for about 1.4 µs.
9. **A vector source shows the floor of the protocol and confirms the engine ranking.** `(reduce + 0 v)` over a
   million-element vector is 1.8 µs and 160 B per element, the fn-value call and nothing else: the vector walk is free.
   Over the same vector the lazy chain costs 9.9 µs, `transduce` 12.0, and `into []` 7.8, the one path that walks the
   items by index without chunk cells (`prog-h-hof-xfitems`, `7822-7833`) before paying its persistent `conj`.
10. **A finite `range` is not reduced by arithmetic.** `(range n)` for n up to 1,048,576 is an eager builder under a
    `LongRange`-named lazy carrier (`core.vs:9194-9230`), so `reduce` takes its lazy arm and walks chunk cells over the
    builder: 6.9 µs and 805 B per element (`reduce-range`) against 1.8 µs and 160 B over a vector. Past 1,048,576 it is
    lazy chunk cells (`prog-h-lzrange`, `9216-9226`), which is why early termination over `(range 100000000)` is free
    by either route (four rows at 0 ms, under 110 KB in total). Clojure's `LongRange` reduces by arithmetic.
11. **A map costs 11 to 19 KB per entry to reduce, by any route.** `pitems` copies the entries into a fresh vector of
    MapEntries first (`program_runtime.vs:19955-19972`), and every route then walks that copy; `reduce-kv` is worse
    still (73.8 µs, 13.7 KB) because its row (`prog--reduce-kv`, `core.vs:9003-9018`) walks the copy as a seq and
    takes each key and value out of its MapEntry with `nth` before a three-argument call. A string costs
    7.4 KB per char lazily and 21 KB through `transduce` with a `completing` fn, the fn-rf protocol again. These rows
    are U2's measure.
12. **`cat` is ten times `mapcat`.** `(transduce (mapcat f) …)` is the kind-7 descriptor: 22 µs and 4.1 KB per
    element. `(comp (map f) cat)`, Clojure's idiom, falls to `prog-h-hof-compfn` (`7682-7690`), so both layers run
    through `rt-vfn` and `cat` walks each inner vector through `seq`/`first`/`next`: 243 µs and 38 KB per element. The
    lazy `mapcat` (`prog-h-lzapplycat` over a lazy `map`) is 137 µs, 25.7 KB and keeps 3.1 KB per element; it exhausted
    the slab at a million elements in the first ordering of the run.
13. **The JUXT case reproduces.** `(first (sequence (mapcat (fn [_] (range 100000))) [1 2 3]))` allocates 41 MB to
    answer one element: `prog-h-hof-xfcat` (`7802-7810`) pushes the whole expansion through the stages regardless of
    the pull's quota, exactly `TransformerIterator`'s buffer. The lazy `mapcat` pays 16 MB for the same answer: the
    eager builder of one `(range 100000)` (reading 10).
14. **A user `lazy-seq` recursion costs what `iterate` costs.** `(reduce + 0 (take n (lz-nats 0)))`: 77 µs, 15.0 KB
    allocated and 3.0 KB kept per element; its allocation is within 2.2 % of `iterate-take-lazy`'s and its kept bytes
    identical to within 32 B (295,459,648 vs 295,459,616). The carrier is the cost, whoever writes it.
15. **`partition-all`**, the one stateful kind measured, reads like the stateless ones: lazy 11.5 µs, 1,661 B and 132 B
    kept per element; the descriptor 10.3 µs, 1,481 B and 42 B.

## 5. The design: a reducible bottom with a lazy view on top

Three independent designs of this core were produced from three angles on 2026-11-05 (the appendix,
[`transducers-from-the-ground-up-designs.md`](transducers-from-the-ground-up-designs.md): memory-model-first,
contract-first, fold-first). They converge on the units of §7; this section carries what they agree on, names the two
places they differ, and cites only lines re-read here. Nothing in it is estimated; the one computed figure says so.

### 5.1 One step protocol

A reducing fn is called at fixed arity, never through an argument pack. Today the library's reducing fns and fn
transducers are `rt-vfn` objects (`cat` `14176`, `halt-when` `14185-14201`, `completing` `14158`, `prog-h-conj-rf`
`14152`, the descriptor's callable face `7872`): `fobj_call` allocates a builder and pushes each argument into it
(`program_runtime.vs:22560-22571`), `vfn_acc` packs the rest as a builder SEQ (`22308-22333`), and the body counts
and walks that pack (`core.vs:14109-14111`); the face builds an `out` builder per step (`7877-7891`). A user-written
transducer's own `(fn ([] …) ([a] …) ([a x] …))` is already a multi-arity `'afn '` object, which `afn_pick` dispatches
by walking its arity list with no packing (`22363-22379`; built by `prog:make-arity-fn/1`, `22358-22362`); it meets the
packing only through the library layers around it, which is where Table B's 110 µs per element goes. Two shapes end
that, and a probe decides between them (§7, F0): a core row minting an `'afn '` of its own (a row's `[& xs]` "would
reach no invoke arm", `22279-22281`, which is why rows write `rt-vfn` today), else a three-slot record of plain
closures `[init complete step]` called through `rt-call0/1/2`, the `clo-invoke2` path that `vec-reduce-plain` measures
at 1.8 µs and 160 B per element. `rt-vfn` stays for the variadic fns (`apply`, `juxt`, `fnil`, `memoize`, the self fn).

`reduced` is a one-slot FORM frame with its own typekey, tested by one load as `lazy-seq?` is (`core.vs:1421-1424`),
not a two-entry map probed per step (`7531-7538`). The tally reads frames by kind (`tl_edges`, `tally.vs:783-808`:
`RT_TK_CLO`, `RT_TK_VEC_FORM`, `RT_TK_ACCB`, `RT_TK_LZSQ`, `RT_TK_CONS`; the value forms of `tl_value_form`, `580-590`),
and a FORM-marked frame of a kind it does not list is walked as a raw frame, its slots held, but never freed
(`tl_freeable`, `639-688`; `884-891`): it would leak for the run. So the new kind is one tally row, a kernel landing
(§7). The marker-slot fallback the first draft named is a value envelope standing in for a typekey, which root
`CLAUDE.md` rule 26 forbids; the existing stand-ins (the map at `7538`, the `js-obj` `vs-reduced` at `2482-2487`) go
with it.

One composed step chain for descriptor stages and user transducers: `(xf rf)` composes right to left into step
closures, or keeps the stage-record interpreter (`prog-h-hof-xfprep` / `prog-h-hof-xfpush`, `7713-7801`) with its
terminal arm calling the next rf instead of pushing into `out`; a user `(fn [rf] …)` is a stage of its own kind inside
a `comp`, so `comp` never falls to `prog-h-hof-compfn` (`7682-7690`); `cat` is `mapcat identity` (kind 7). Deleted in
the same change (root `CLAUDE.md` rule 13): `prog-h-rf-*`, the per-step `out` and `stopped` builders,
`prog-h-xf-transduce`, `prog-h-rf-reduce`, `prog-h-hof-xfrun` / `xfitems` / `xflazy`. Done bar (Tables B and C):
`transduce-user-xf` ≤ 2× `transduce`; `transduce-fn` ≤ 1.2× `transduce`; `cat-xf` ≤ 1.5× `mapcat-xf`. The
`transduce-fn` delta (3,664 vs 1,680 B per element) has no visible allocation in the `'afn '` arm, so the unit's first
step attributes it with a `vs.memstat` lap before the bar is read.

### 5.2 Every source reduces itself, and offers a cursor

`rt-reduce source rf init` dispatches once per representation and never per element: a vector by index (today's
non-lazy arm, `7501-7509`, the measured floor) and later by its leaves; a map by the key and value vectors `pitems`
already reads before it copies (`k7keys` / `map_vals`, `program_runtime.vs:19959-19960`), with a three-argument step
for `reduce-kv` and a MapEntry minted per step, as the iteration's temporary, for a two-argument one, later by the
node walk `hm_dump_kv` takes (`hamt.vs:2827-2871`); a list by its nodes as `lix` walks them (`19988-19996`) without
the builder; a string by code points; a range by arithmetic; a sorted collection in order. `pitems`'s realize-whole
arm (`lzall`, `19955`) and its MapEntry copy leave the reduce path; they stay for the rows that must realize whole
(`count`, `=`, `pr-str`, `vec`). The generators `(range)`, `iterate`, `repeat`, `cycle`, `repeatedly` and the finite
range of every size become one state block and a step, reduced by a loop (today `(range n)` with Long bounds is an
eager builder under a lazy carrier up to 1,048,576 elements, `9194-9212`, and a carrier per 32 past that; any other
number is `num-range`'s uncapped builder, `9231-9247`). The host seqs are unfolds with a cursor each: `line-seq` a
reader position (`core.vs:11446-11449`; `interop.vs:712-719` for a `BufferedReader`), `file-seq` a pending-path stack
(`19339-19345`), `tree-seq` a depth-first stack (`13817`, with `xml-seq` and `flatten` riding it), `reductions` an
accumulator (`13803-13808`), `seque` the source itself (`17192`), `iterator-seq` the refusal it is (`17185`). `re-seq`
is a matcher cursor in Clojure and an eager builder in this kernel (`rt_re_seq`, `program_runtime.vs:84595-84620`):
decision (n). A user `(lazy-seq body)` keeps the carrier it is (`1428-1434`): it is the contract `lazy_seq_test.vs`,
`lazy_atom_test.vs` and `pkt_a4_lazy_test.vs` pin; it is read as an unfold, and only the library stops minting a
carrier per element around it. Every source offers a cursor (position plus step, a small immutable value) for the
view and for multi-source steps.

A cheap unit of its own: the carrier's states `[0 f]`, `[1 tid f]` and `[2 v]` are kernel vector literals (`1431`,
`1513`, `1529`), and `[i]` costs 4,896 B allocated and 1,568 B kept a call (`valuescript@ebbdac9e7:bench/memcost/opcost.vs:16`); as 2- and
3-slot frames they are 32 B each (class 3, `alloc.vs` `class_to_block_size`). Whether a frame round-trips as an atom's
value is unverified (no row stores one today): a probe, then the edit or the refusal recorded (§7, U1b).

Done bar: `reduce-range` ≤ 1.5× `vec-reduce-plain`; `map-reduce-kv` and `map-reduce-entries` under 1 KB allocated
per entry; `iterate-take-xf` under 1 KB allocated and 100 B kept per element; the 1,000,000 pass of `xf_bench.vs`
prints `DONE`. `lz-nats-take-reduce` is measured and recorded, not a bar: its head is the caller's (§3.5).

### 5.3 The library is transducers plus contexts

The collection arity of each sequence function is `(sequence (xf …) coll)`; `mapv`, `filterv`, `into` build with a
transient in one pass (today `into` drains a builder with a persistent `conj` per element, `8012-8017`); `run!`,
`doseq`, `some`, `every?`, `count`, `last`, `frequencies`, `group-by` are reduces with `reduced` for early exit; `map`
over several colls is a cursor step. Two pull widths are pinned and both are kept: the HOF family realizes 32 SOURCE
items a step over a chunked source (`pkt_a4_lazy_test.vs:52-61`: 32 calls for `(first (filter … (range 1 50)))`, 49
for `(nth (map g (range 1 50)) 32)`, `[32 32]` for chained maps), `sequence` buffers 32 OUTPUTS, and `take`,
`take-while`, `take-nth`, multi-coll `map`, `interleave`, `partition`, `interpose`, `distinct`, `dedupe` and every
unfold are width 1 (`core.vs:6968-6990`; `pkt_a4_lazy_test.vs:62-75`). The async context today is the six
`prog-h-*-async-wasm` rows (`core.vs:4401-4453`), reached from `map`, `filter`, `take`, `drop`, `take-while` and
`drop-while` when the source is an async iterable (`7172`, `7175`, `6146`, `6155`, `7370`, `7372`), each its own
recursion over `prog-h-aiter` (`4385`) and VFuture continuations, not the staged engine; it becomes one context over
the same step record. The streams (`>!!`, `<!!`, `poll!`) are a third context; whether a stream takes a transducer at
creation, as core.async's `(chan n xf)` does, is decision (m). Done bar: `into-xf` ≤ 1.3× `filterv-mapv`; the 27
`prog--*` rows whose own form mentions `lazy-seq` (§7) reduced to the view's own rows; every realization count of
`pkt_a4_lazy_test.vs:52-81` unchanged.

### 5.4 The lazy view, the lipstick

One producer: a cursor over a source, a transducer run, and a cache of realized chunks. The designs differ on its
blocks, and the choice is the operator's (decision b): keep today's five frame shapes (carrier, cell, chunk cell,
counted chunk cell, named chunk cell: `1428-1455`, `6992-7023`) so that every reader is untouched, or a new chain of
nodes `[items count next]` with `items` a builder and `next` an atom per chunk, at about 16 B per element kept
(computed, not measured: one 288 B items block, one 128 B atom, one 64 B node and one 32 B state per 32 outputs, from
`alloc.vs`'s class sizes; the first measurement is U3's `hold-head` row). What either arm must keep, the readers'
contract: `prog-h-lzclass` (`1475-1483`: a named carrier's class in slot 3, a cell's class by its frame count, 3, 4 or
5), `chunked-seq?` (`7440-7449`), `class` (`15579-15582`), `instance?` through `interop.vs:69-112`, the chunk rows
`7451-7475` and the `for` expansion (`macros.vs:1560-1590`); the pins by line: `pkt_a4_lazy_test.vs:211-221`,
`collate_a5a2smap_test.vs:105-106`, `intrinsic_callee_drift_test.vs:75`, `pkt_a6d_class_model_test.vs:31`,
`pkt_a3_exceptions_test.vs:170`, `fin_u12_map_entries_test.vs:42-43`, `up1_value_model_test.vs:67`. The first arm
moves none of them; the second must carry the class in a slot of its own and answer `chunk-first` and
`chunked-seq?` from a node, keeping `(chunked-seq? (map inc [1 2]))` false and `(chunked-seq? (seq (map inc [1 2])))`
true. What both must do: every slot that holds a value a scope may toss is written through a counted store
(`rt-accpush` / `rt-acc-set`, the store rule, `program_runtime.vs:17165-17193`, `25222-25240`), never through
`frame-set-slot-offset`, so that dropping the head can free the chain (today nothing in the chain is a counted
store, §3.5); a realized chunk's tail is an atom under `lazy-force`'s own protocol (one claim CAS, one publish CAS, a
loser spins, a self-claim throws: `1504-1538`), the "every lazy-seq cell is an ephemeral atom" ruling
(`docs/semantics.md:296`) kept per chunk; the pull fills one chunk and its buffer dies with the pull, not `sequence`'s
`out` for the seq's life (reading 8). `prog-h-lzxf` (`7977-7993`) is the prototype minus the cell-walk source and plus
the cursor.

`eduction` becomes Clojure's: a reducible value `[xf coll]` whose reduce runs the transformation afresh and whose seq
is the view. Today's row is a cached view for a descriptor and an eager `(seq (transduce …))` for a fn transducer
(`14213-14215`), so `(eduction cat (repeat [1]))` never returns. The hazards and their answers: _mapcat buffering_ (the
JUXT case, reproduced at 41 MB for one output, reading 13): the kind-7 step reduces the inner source with the
downstream step and `reduced` at the pull's quota stops it, so the buffer is the chunk plus one inner step; that needs
the inner source to reduce natively with the tag (§5.2 first). _Realizing ahead_: the pinned widths (§5.3). _Zip and
multi-source map_: cursors. _Stateful state inside a view_: the run's record is written only by the thread that wins
the claim, thread-confined by the CAS (root `CLAUDE.md` rule 11); the chunk buffer is a slab-resident builder held by
the pending atom's payload, reachable from whichever thread wins, never a per-thread scratch (rule 12; eve's `xf-seq`
keeps its buffer in an atom for the same reason, `eve/src/eve/thread/fold.cljc:122-128`). _`pmap`_: a view whose pull
keeps `(+ 2 W)` chunk futures in flight, its current contract (`docs/semantics.md:560-566`), its joined partials taken
into the realizing scope with `rt-take` (`program_runtime.vs:27373`). _The bridge's rule_ (§3.6): a view made inside a
request's loop must cost the unit nothing after its toss; `lazy_seq_in_loop_unit_test.vs` is the bar.

### 5.5 The fold engine owns parallel dispatch, and only the explicit spellings reach it

A splittable source (a vector by `subvec` slices as `prog-h-par-slices` cuts them, `core.vs:7272-7278`; a range by
arithmetic; a map by its key and value vectors; not an unfold, a user lazy seq or a view over one) answers slices;
each descriptor kind carries its recipe as data (stateless: map, filter, remove, keep, mapcat; split-merge: take,
dedupe, distinct, the recipes of `docs/auto-par-fuse/phase-5-stateful-split-merge.md` §2.1-2.3 as `flush-split-merge`
writes them today, `macros.vs:2712-2747`; sequential: everything else, and a user transducer unless marked); a stage
record is minted per slice, as `par-xf-apply` does today by calling `sequence` per chunk (`19666`), never shared
across slices (rule 11); the engine takes the fold only when the reducing fn carries a combiner, the source splits,
its count reaches the chunk floor and `available-processors` is above one on a non-worker (`19784-19790`), else the
plain loop; the slices run as units through `prog-h-par-dispatch` and `prog-h-future-spawn` (`7223-7262`,
`19767-19782`) and their partials cross the worker boundary by the hand-off that ships (`rt-unit-end-hold` /
`rt-take`, `program_runtime.vs:27368-27373`), combined on the joiner. The chunk rule is a decision (g2): VSv1's
`(max 1024 (ceil-div N P))` (`docs/auto-par-fuse/cross-thread-contract.md:16-20`, the rule behind its measured 4.1×,
`docs/scaling-solutions-design.md:164-176`) or eve's measured sizing, a slice's work at least ten times its swaps'
cost (`eve/src/eve/thread/fold.cljc:179-190`). Hostless, K is one and every context is the sequential loop: Table A's
`thread-last` collapses onto `transduce`. This changes one shipped contract: today `pmap-sync`'s three-argument
combiner _"is accepted and ignored (it rides the outer reduce the caller writes)"_ (`docs/semantics.md:546-549`);
under U4 a combiner is what makes a fold split, and the test that pins the old reading is re-pinned.

The rule the fold-first design adds, and this document adopts: a plain `reduce` or `->>` never splits. Parallel
dispatch needs a named combiner (`fold` with eve's three arities, `=>>`, `pmap`, `pmap-sync`, or `^{:combiner f}` on
the reducer, which the analyzer drops today: `evidence-ten-readers.md:952`, "metadata ignored, serial"), because the
D1 contract of `docs/auto-par-fuse/README.md` §2 ("auto-parallelism only applies to fragments that the compiler has
proven to be side-effect-free") is a compile-time purity proof, and the restored hook does not make it: its parallel
path classifies by head name only (`-par-safe-head?`, `macros.vs:2654-2664`; no purity read anywhere in
`2600-2940`, while `purity-infer` exists at `3951-4025`), so a side-effecting `(map f)` under a `->>` inside a walked
form dispatches per chunk under a mesh host today. `par-xf-apply` (`core.vs:19651-19667`) is already the run-time
classifier the engine generalizes. eve's `fold` is the same vocabulary written once over eve's pools
(`fold.cljc:1-37`); on VS it runs over `eve/adapters/thread/vs` (mailboxes on `vs.thread/mesh-spawn`), no fold test has
yet run on VS (`eve/test/eve/runner/vs_main.vs:12-22` runs the thread-host suite only), and both eve (`thread.cljc:203`)
and VS (`macros.vs`) define `=>>`: decision (g) carries the collision.

The hook: the operator's ruling of 2026-08-06 retired the auto-par-fuse fusor as a descope and named the window this
arc sits in, verbatim (`docs/port-gap-analysis/evidence-ten-readers.md:948`): _"We can also ease up on the par/fuse
requirements. Those are big. We can ship a traditional, non-auto-parallel-fusing-runtime for now. Once we get the core
lang ported, we can experiment with building par/fuse back into the working runtime."_ L11 C3 restored the rewrite as
the retired macro shape; the engine above is the other way to build it back. What remains of the hook is a choice
(decision c): keep the sequential fusion (`auto>>`, one `(sequence (comp …))` per chain, value-preserving) with
`auto-explain` as its diagnostic, or retire the whole-program walk and leave fusion to the explicit `x>>`; either way
the compile-time cost gate (`2789-2814`) and the `auto-par>>` shape go, and `=>>`'s per-chunk `take`
(`docs/semantics.md:568-571`; a lane pin, `docs/port-gap-closure/lanes/L06-auto-parallel.md:397-398`, carried by
`test/xfail/auto-parallel/l06_c2_auto_par_stateful_test.vs`) is a decision of its own (d).

### 5.6 Memory, by construction

Per-element temporaries are the loop iteration's and die at its close (L24); the long-lived blocks of a run are the
stage record, the accumulator and the output; a generator is one state block; a view's chunks are counted and
dropped with the view; a fold's partial is the one value that crosses its unit's end. Nothing here needs a journal, a
scan, an arena or a zeroing (root `CLAUDE.md` rule 12), and no block kind is minted that the tally does not read. What
this arc cannot move, named: the box table's 48 B per summed element (reading 3); the reducing-fn call at 1.8 to 1.9
µs (`vec-reduce-plain`, `loop-fnval`); and the head a caller's scope keeps across a reducing call (§3.5), which is
locals clearing, a separate decision (e).

## 6. What is lost, and the injest objection

**Lost:** laziness as the substrate. Not lost: the contract. `test/vs/lazy_seq_test.vs` pins "nothing runs at
construction; each step runs once; an infinite seq costs only what is read"; `lazy_map_filter_test.vs` pins
`(first (map inc (range)))`, `(nth (map inc (range)) 10000)`, multi-coll map with one infinite coll, `(into {} (map
vector [:a :b] (range)))`; `pkt_a4_lazy_test.vs:52-81` pins the realization counts and `:209-235` the chunk model
(32-wide `chunk-first`, a vector's seq `counted?`, a map output's not). A cached view over unfolds satisfies all of it
when it keeps the two pull widths (§5.3). What changes observably: `eduction` stops being eager for a fn transducer
and either re-runs (Clojure) or caches (decision a); a user `lazy-seq` body is unchunked, as now.

**The injest objection, answered on this runtime.** On the JVM the objection holds: a lazy cell is three small heap
objects the young generation collects for free, so default laziness costs thunking and chunking amortizes that, and
injest's opt-in `x>>` captures the 2-3× that fusion adds. Here every lazy step is a frame, every carrier an atom with
a compare-and-swap realization and three kernel-vector states, costing 8.5 to 14.7 KB allocated and 1.5 to 3.0 KB
kept per element per unchunked layer (Table A), and the chunked chain keeps four times what the transducer path keeps
after the call over a range and ten times over a vector (§3.5). "You can build laziness on top of transducers" is
`sequence`, measured here at +6 to +9 % over `transduce`. The trade is therefore: pay 6-9 % on the views a program
actually walks lazily, instead of paying the carrier on every pipeline and the generator cost on every `iterate`.
That is the opposite of the JVM's trade, and the reason the question has a different answer in VS than in Clojure.
What the trade does not remove is the head a caller holds across a reducing call: a user `lazy-seq` walked by
`reduce` keeps its chain until the form closes on this runtime whatever the library does (§3.5), a decision about
locals clearing, not about transducers.

**What this does not fix, named so it is not charged here:** the ~10 µs and ~1.3 KB per element that every engine
pays today (readings 2 and 7) is the call protocol, boxed arithmetic through the numeric tower, and builders, not the
lazy model; the fold's parallel dividend needs a mesh host and wabt (§3.4); the box table leak is its own unit.

### 6.1 cohost

cohost, the operator's other Clojure, runs Clojure 1.12's `core.clj` unchanged on each host it adapts (jvm, jolt, jank,
cljs, lpy, cljw, phel, lg, cljrs; ValueScript is not among them, and its host plan names five others:
`cohost.cljc/doc/hosts/PLAN.md:1`). Its codemod turns `(new clojure.lang.LazySeq f)` into the host's `:lazy-seq`
capability, its shim carries its own `TransformerIterator` over `host/lazy-seq*` and an atom buffer
(`src/cohost/shim.cljc:1269-1300`), and chunk fns are taken from a host only when the adapter has `:chunks`
(`src/cohost/policy.cljc:95-99`; a host's own seqs need not be chunked, `doc/REPORT.md:817-819`). Were VS added, a
cohost'ed program would run `core.clj`'s `map`, `filter`, `for` and `sequence` over whatever VS supplied for
`:lazy-seq`, `:chunks` and `reduced`: the transducers-first library of §5.3 would be bypassed form by form, and only
the view's carrier, the chunk API, the `reduced` tag and a reduce dispatch cohost's `IReduceInit` test could name
(`shim.cljc:503-504`) would be consumed. So this arc is a VS-native core, not a cohost host; the parts it must keep
stable for that future are exactly decision (b)'s readers and §5.2's reducible protocol.

## 7. Scope: the units, counted

Surfaces, measured 2026-11-05 on `e000a1ff8`:

| surface                                                                        | count                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    |
| ------------------------------------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `core.vs`                                                                      | 19,812 lines; 2,578 `defn` (`grep -cE '^\s*\(defn[ -]'`); 1,168 `prog--` rows                                                                                                                                                                                                                                                                                                                                                                                                            |
| `prog--` rows that mention `lazy-seq`                                          | 27 whose own form does (20 in code: seq, drop/2, nth/2, drop-while/2, repeatedly/1, chunked-seq?/1, partition-by/2, rseq/1, concat/0, concat/1, iterate/2, cycle/1, with-meta/2, sort/1, sort/2, sort-by/2, sort-by/3, reductions/2, seque/1, file-seq/1; 7 in comments only); 50 counting each row's span up to the next `prog--` row, helpers included (the list in the first draft)                                                                                                   |
| `lazy-seq` mentions / `chunk` mentions in `core.vs`                            | 133 lines / 271 lines case-sensitive (286 case-insensitive)                                                                                                                                                                                                                                                                                                                                                                                                                              |
| the lazy block                                                                 | `core.vs:1380-1700` (the LZSQ carrier, cells, walkers: the live carrier); `1857-3291` (VSv1's `vs-*` seq, combinator and generator family over `host-lazy-seq` / `cons-cell`: 77 defns, five with a caller outside the block, the rest unreachable); `3458-3619` (`print-lazy`, `print-seq-items`); `4385-4453` (the live async arms); `4480-4830` (the unreachable async family and its four `*-transducer` rows); `6956-8300` (HOFs, chunk cells, descriptors, engine, sequence, into) |
| `reduce`, `reduced`, `transduce`, `completing`, `cat`, `halt-when`, `eduction` | `7484-7541`, `14109-14216`                                                                                                                                                                                                                                                                                                                                                                                                                                                               |
| descriptor kinds                                                               | 17 (1 to 9, 11 to 18) + `comp` as kind 10: eighteen kind numbers (`7651-7675`, `8179-8188`) against Clojure's 20 transducer arities                                                                                                                                                                                                                                                                                                                                                      |
| the call protocol                                                              | `program_runtime.vs:22272-22292` (`rt-vfn`), `22308-22333` (`vfn_acc`), `22358-22379` (`'afn '`), `22560-22575` (`fobj_call`); the tally's kinds `tally.vs:580-590`, `639-688`, `783-808`                                                                                                                                                                                                                                                                                                |
| the compiler                                                                   | `analyzer.vs:3804-3869` (the hook; its arm at `3881-3882`); `macros.vs:2552-2935`, `4072-4089`; `purity-infer` `3951-4025` (not consulted on the parallel path)                                                                                                                                                                                                                                                                                                                          |
| kernel rows                                                                    | `program_runtime.vs` `rt-xf-new` / `rt-xf-new-n` (`25198-25206`), `pitems` / `lix` (`19950-19998`), the unit hand-off `rt-unit-begin` / `rt-unit-end-hold` / `rt-take` (`27329-27373`), `rt_re_seq` (`84595-84620`); `kernel/wasm/lazy.vs` (11,942 B) and its two importers (`runtime.vs:4000-4007`, `serial.vs:94-117`)                                                                                                                                                                 |
| the second lazy HOF library                                                    | `src/vs/cljs/seq.vs` (9 `lazy-seq` bodies), routed by `analyzer.vs` for ClojureScript namespaces                                                                                                                                                                                                                                                                                                                                                                                         |
| the corpus's own use of the sequence library                                   | 0 code-level call sites in the twelve non-core corpus files (9 docstring lines, §3.6); the toolchain programs: `map` 179, `filter` 109, `reduce` 98, `into` 69, `doseq` 53, `lazy-seq` 2; Veil: `for` 14, `into` 17, `reduce` 11, `map` 9, `filter` 7                                                                                                                                                                                                                                    |
| tests                                                                          | 620 `_test.vs` files under `test` (681 `.vs`); the pins by contract in §7.1; 126 files under `test-xfail`, 30 of them on this surface                                                                                                                                                                                                                                                                                                                                                 |
| the designs                                                                    | three, in the appendix (`transducers-from-the-ground-up-designs.md`, 335 lines)                                                                                                                                                                                                                                                                                                                                                                                                          |

**The kernel change list, one landing** (root `CLAUDE.md` rule 22; every item unit-gated on the probe pair before the
one rebuild): (1) `fobj_call` / `afn_pick` fixed-arity calls for core rows (`program_runtime.vs:22358-22379`,
`22560-22575`); (2) the `reduced` typekey row in `tl_value_form` (`tally.vs:580-590`); (3) `pitems` / `lix` off the
reduce path (`19950-19998`); (4) `rt-xf-new` (`25198-25206`) if the descriptor's hold changes; (5) per decision (f),
`kernel/wasm/lazy.vs` with its importers (`runtime.vs:4000-4007`, `serial.vs:94-117`), each with the WAT mirror
re-mirrored (`scripts/dsl-port-gate` IDENTICAL). The prices are `toolchain/prices.tsv`'s rows, dated and
receipted, the only citable figures: a kernel rebuild 1,236 s (row 14); a kernel landing 2,022 s (row 16: rebuild
1,236 + linkstream 4 + link 347 + land 435); a records-only landing 786 s (row 15); a probe pair 360 s (row 17); the
gate battery 568 s (row 20) and the whole suite 4,800 s (row 21) are not landing steps. Nothing else here is a time.

The units, in dependency order. Each is lane work per `docs/procedure.md` (edit per form, mint the changed records,
land per §3); each names its done bar as a gate line and its expected scoreboard delta as a bench row (rule 18), and
deletes what it supersedes in its own change (rule 13).

| unit | what                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   | where                                                                                                                                                                                                                   | done bar (gate line)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 | measured by                                                                                                                                |
| ---- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------ |
| U0   | the measurement                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        | `valuescript@ebbdac9e7:bench/xf/xf_bench.vs`, `xf_bench2.vs`, `xf_bench3.vs`                                                                                                                                                               | this document                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        | done 2026-11-05                                                                                                                            |
| U0b  | the consumers' shapes, so that every later bar on them is a measured ratio: `(for [x (range n)] …)` reduced and counted; `(doseq …)` over a vector and a map; `(line-seq rdr)` over 100,000 lines; `(re-seq re s)`; `(count (concat a b))`, `(interleave a b)`, `(partition 32 (range n))`; `(sort v)`, `(group-by even? (range n))`, `(frequencies …)`; `(reduce + (keys m))`; `(pmap f (partition-all 1024 (range n)))` on one thread; `vs.cljs.seq`'s `map` over a 100,000-vector; one `>!!` / `<!!` hand-off per element                                                                                                           | `vs/bench/xf/xf_bench4.vs`                                                                                                                                                                                              | the rows exist, run once on `e000a1ff8`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              | the ROW lines                                                                                                                              |
| F0   | the probes, before any edit: the attribution of the lazy rows' 151 B per element (a `vs.memstat` lap by size class, `lazy-nested` against `transduce`, and `iterate-take-lazy`); can a core row mint an `'afn '` callable at 0/1/2 args; does a 2-slot frame round-trip as an atom's value through `rt-atom-new` / `js/kr.runtime_cas_BANG` / `rt-atom-peek`; the mesh baseline on this pair (needs wabt)                                                                                                                                                                                                                              | a scratch member in a session (`docs/procedure.md` §1); `tally.vs:580-590`, `639-688`, `783-808`; `toolchain/wasm-threads/tests/run.py --host node`                                                                               | the ledger carries the four answers and one PASS / FAIL / INVALID line per mesh row                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  | `vs -e` of the probe forms; `python3 toolchain/wasm-threads/tests/run.py --host node --only l06-c1-par-equals-serial-mesh l06-c10-engine-speedup` |
| U1   | the step protocol: fixed-arity reducing fns (`'afn '` or the record, per F0), `reduced` as a typekey with its tally row, one composed step chain for descriptor and fn stages, `comp` of a descriptor with a fn no longer a composed fn; `prog-h-rf-*`, the per-step `out` and `stopped` builders, `prog-h-xf-transduce`, `prog-h-rf-reduce`, `prog-h-hof-xfrun` / `xfitems` / `xflazy`, the map `reduced` and `vs-reduced` deleted                                                                                                                                                                                                    | `core.vs:7531-7541`, `7682-7690`, `7734-7990`, `14109-14215`, `2482-2487`; `program_runtime.vs:22560-22575`, `22358-22379`; `tally.vs:580-590` (one row)                                                                | `transduce-user-xf` ≤ 2× `transduce`; `transduce-fn` ≤ 1.2× `transduce`; `cat-xf` ≤ 1.5× `mapcat-xf`; `grep -c 'prog-h-rf-n' src/vs/core.vs` = 0; `vs test up1_value_model comp_transducers fin_u1_core_names injest pkt_b3_bodies collate_a4a3dsl` green                                                                                                                                                                                                                                                                                                                                                                         | Table B; Table C `cat-xf`; the grep; the tests                                                                                             |
| U1b  | the carrier's states as 2- and 3-slot frames (probe-gated by F0; independent of U1)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    | `core.vs:1428-1455`, `1504-1538`                                                                                                                                                                                        | `iterate-take-lazy` kept < 600 B and alloc < 6,000 B per element at 100,000; `vs test lazy_atom lazy_seq pkt_a4_lazy` green; the mesh pin `g1_y5_lazy_contention_direct` still agrees                                                                                                                                                                                                                                                                                                                                                                                                                                                | Table A `iterate-take-*`; the tests                                                                                                        |
| U2   | native reduce per representation, cursors, the generators, the finite range and the host seqs as unfolds, `pitems` off the reduce path; `re-seq` per decision (n)                                                                                                                                                                                                                                                                                                                                                                                                                                                                      | `core.vs:7484-7524`, `9003-9017`, `9194-9247`, `9278-9315`, `7428-7429`, `7060-7083`, `11446-11449`, `13803-13817`, `17185-17192`, `19339-19345`; `interop.vs:712-719`; `program_runtime.vs:19950-19998`, `84595-84620` | `reduce-range` ≤ 1.5× `vec-reduce-plain`; `map-reduce-kv` and `map-reduce-entries` < 1 KB allocated per entry; `iterate-take-xf` < 1 KB allocated and < 100 B kept per element; the 1,000,000 pass of `xf_bench.vs` prints `DONE`; every count of `pkt_a4_lazy_test.vs:52-81` unchanged; `pkt_b3_bodies_test.vs:59-71`, `fin_u1_core_names_test.vs:86-90`, `:117-120`, `pkt_c5_misc_test.vs:129` and the regex suite green; `scripts/dsl-port-gate` IDENTICAL                                                                                                                                                                        | Tables A, B, C; the tests; the gate                                                                                                        |
| U3   | the view: one producer over cursor and run, counted stores, an atom per chunk, the pull's buffer dying with the pull; the lazy collection arities and `vs.cljs.seq` as views; `into` / `mapv` / `filterv` through a transient; `eduction` per decision (a); `mapcat` bounded by the quota; multi-source `map` by cursors; the live async arms as one context; `prog-h-lz*`, `prog-h-lzxf*`, `prog-h-fx*`, `prog-h-lzpmap`, `prog-h-coll-count-from`, `prog-h-coll-iterate-next`, `prog-h-lzcycle`, `prog-h-lzrange` deleted in the same change                                                                                         | `core.vs:1380-1700`, `4385-4453`, `6956-8300`, `14203-14216`; `src/vs/cljs/seq.vs`                                                                                                                                      | every file of §7.1's lazy, generator, xf-context and realization rosters green; `vs test cljs`; `VS_TEST_DIR=src/repl/test vs test lazy_test print_test output_test` green; `lazy_seq_in_loop_unit_test.vs` reads +0 and moves from `test-xfail` to `test`; `sequence` ≤ 1.1× `transduce` and its kept ≤ 1.3× `transduce`'s; `lazy-nested` kept ≤ `sequence`'s; `hold-head` kept ≤ today's 199 B per element; `into-xf` ≤ 1.3× `filterv-mapv`; `juxt-first-sequence-mapcat` ≤ 1 MB allocated; `grep -c 'frame-set-slot-offset'` over the view's builders = 0; each deleted name at 0; `(first (eduction cat (repeat [1])))` answers 1 | Tables A and C; the greps; the tests                                                                                                       |
| U4   | the fold engine: `split` per splittable source, the recipe per kind, run-time K from W and n, explicit combiners only (the `pmap-sync` combiner contract re-pinned); `par-xf-apply` and `=>>` on it; eve's VS adapter composing it (decision g)                                                                                                                                                                                                                                                                                                                                                                                        | `core.vs:7223-7348`, `7696-7707`, `19651-19667`, `19767-19790`; `thread.vs` callers; `docs/semantics.md:544-606`                                                                                                        | hostless `thread-last` ≤ 1.1× `transduce`; under the Node mesh with 4 workers `scaling_fold.vs` answers the serial checksum with wall(serial) / wall(4w) ≥ 1.6 (`scripts/check-scaling`'s invariant; its own record 1.91 to 2.07 on this box's class, and `scaling-solutions-design.md:1234-1241`'s negative scaling of 2026-10-11 the floor to beat) for the `pmap` spelling and the `fold` spelling alike; `vs test fin_u6_semantics tl_04a_transducible_classification injest` green; `bb test:vs-thread` with eve's fold rows, or the statement that they do not run on VS                                                       | Table A; the mesh runs; the tests                                                                                                          |
| U5   | the hook per decision (c): sequential fusion only, or retired; the cost gate and the `auto-par>>` shape deleted; the `test/xfail/auto-parallel` pins re-pinned under rule 13                                                                                                                                                                                                                                                                                                                                                                                                                                                           | `analyzer.vs:3804-3869`, `3881-3882`; `macros.vs:547-556`, `2635-2766`, `2771-2935`; `test/vs/auto_par_fuse_test.vs:43-57`; `test/xfail/auto-parallel/*`                                                                | the three probes of `xf_bench.vs`'s header answer the fused sequential form or the plain form; no `->>` expansion contains `pmap-sync` or `partition-all`; `grep -c 'estimate-seed-size' src/vs/macros.vs` = 0; `vs test auto_par_fuse tl_04a_transducible_classification` green                                                                                                                                                                                                                                                                                                                                                  | the probes; the greps; the tests                                                                                                           |
| U6   | what no earlier unit supersedes: VSv1's `vs-*` family and the unreachable async family deleted by name (`vs-map`, `vs-filter`, `vs-take`, `vs-drop`, `vs-concat`, `vs-interleave`, `vs-map-lazy`, `vs-filter-lazy`, `vs-doall`, `vs-lazy-seq`, `make-async-iterator`, the `*-async` steps, `map-transducer`, `filter-transducer`, `take-transducer`, `drop-transducer`, `vs-isReduced`, `print-lazy`, `print-seq-items`; `node-seq`, `vs-seq`, `vs-cons`, `vs-first`, `vs-next` kept, they have callers); `kernel/wasm/lazy.vs` per decision (f); the block comment (`6968-6990`) and `docs/semantics.md` §Parallel dispatch rewritten | `core.vs:1857-3291`, `3458-3619`, `4480-4830`; `kernel/wasm/lazy.vs`, `runtime.vs:4000-4007`, `serial.vs:94-117`; the docs                                                                                              | each name at 0 by grep; `grep -c 'js/Array.of' src/vs/core.vs` from 10 to at most 8; `grep -c chunk src/vs/core.vs` under 60 (case-sensitive); `scripts/check-import-dag` green                                                                                                                                                                                                                                                                                                                                                                                                                                                | the greps; the gate                                                                                                                        |

**Lane D3 (2026-11-23 ET): the bars the plan dropped, re-derived on CP17 (pair 9556c54e) and fixed at their producer
where it is corpus code.** Receipts: `valuescript@ebbdac9e7:bench/runs-2026-11-23/d3/` (`before/`, `after/`); pins:
`test/vs/tatwd_d3_bars_test.vs` (on CP17: 33 passed, 4 failed — the four bars below it moves).

| row                                 | bar                | the record             | re-derived on CP17                                                          | producer, change                                                                                                                                                                                                                                                                      |
| ----------------------------------- | ------------------ | ---------------------- | --------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| K7: `transduce` kept, 10^6          | < 4 B / el         | 106 B (U2.1-RESULT)    | **2.12 B**, live blocks after the row in a fresh process                    | none: a CORRECTION — the 106 B was a lap's flow across rows (the next row's deferred frees land in it: the same lap reads −8.4 B here); `transduce` is F1-fused                                                                                                                       |
| `sequence` ≤ 1.1× `transduce`, 10^6 | 1.1×               | 2.0–3.1× (U3's commit) | 14,026 / 5,667 ms = 2.47×; kept 34.6 against 2.12 B                         | `analyzer.vs` F1: `(reduce F INIT (sequence XF X))` is a site (the purity gate kept); F6 C9, which reads every reduce first and rebinds its source, reads the view as its chain (`f1-view-chain`) — without it the probe pair compiled the site unfused unless `VS_F5=0` or `VS_F6=0` |
| `eduction`                          | (U3's view)        | —                      | 15,366 ms = 2.71×                                                           | F1: `(reduce F INIT (eduction XF… X))` is a site (no gate: Eduction.reduce is transduce)                                                                                                                                                                                              |
| `into-xf` ≤ 1.3× `filterv-mapv`     | 1.3×               | —                      | 15,155 / 4,268 ms = 3.55×                                                   | F1: `(into [] XF X)` read as into/3's own `(persistent! (transduce XF conj! (transient []) X))`                                                                                                                                                                                       |
| the stage runner, a held xf         | —                  | —                      | 1,000,017 class-5 blocks at 10^6                                            | `core.vs` `prog-h-hof-xfstep` walks stages by self-calls: a loop carrying an offset minted its carry scope's 128-B keep block every entry                                                                                                                                             |
| `map-reduce-kv` / `-entries`        | < 1,024 B / entry  | 2,109 / 3,258          | 2,087 / 3,236: the key vector 1,523, the value vector 480, a MapEntry 1,155 | open — kernel port rows (`pg_hm_keys` / `pg_hm_vals` / `hamt_enum` build whole vectors; a MapEntry is a 2-slot kernel vector)                                                                                                                                                         |
| the local multi-arity call          | ≤ 2× defn-as-value | 2.06×                  | 1,022 / 462 ns = 2.21×, 0 B a call                                          | open — kernel port (`afn_pick`'s list walk; `sv_alam`'s cons list)                                                                                                                                                                                                                    |
| `juxt-first-sequence-mapcat`        | ≤ 1 MB             | —                      | 59 MB                                                                       | open — the view's pull does not stop an inner reduce at its quota                                                                                                                                                                                                                     |

### 7.1 The pins, by contract

The rosters a unit's bar names, with the search that produced each (over `test`, 2026-11-05):

- _the carrier and laziness_ (`grep -rl --include='*_test.vs' lazy-seq test`, 16 files): `collate_a5a2smap`,
  `direct_core_variadic`, `l07_c14_realized`, `lazy_atom`, `lazy_map_filter`, `lazy_seq`, `macros_by_name`,
  `nnext_core`, `nth_errors`, `pkt_a3_exceptions`, `pkt_a4_lazy`, `pkt_a5_meta`, `pkt_b3_fixes`,
  `q6_knc_nth_guard_swallow`, `swap_escape`, `up1_callpath_apply_multi_arity` (all `test/vs/`);
- _the unbounded generators_ (`grep -rlE '\(range\)|\(iterate|\(repeat |\(cycle|\(repeatedly'` over the 681 `.vs`
  files): 74 to 77 by pattern;
- _the xf contexts_ (`grep -rlE '\(transduce |\(eduction |\(sequence |\(into \[\] \('`): 23; with `\(into \S+ \(`
  in place of the vector form, 59;
- _realization_ (`grep -rlE '\(realized\? |\(doall |\(dorun '`): 20 `_test.vs` files, 22 over all `.vs`;
- _the chunk model and the class names_: `pkt_a4_lazy_test.vs:209-235`, `collate_a5a2smap_test.vs:105-106`,
  `intrinsic_callee_drift_test.vs:75`, `pkt_a6d_class_model_test.vs:31`, `pkt_a3_exceptions_test.vs:170`,
  `fin_u12_map_entries_test.vs:42-43`, `up1_value_model_test.vs:67-100`;
- _the memory bars_: `carry_custody_test.vs`, `swap_escape_test.vs:208-215` (a realized value survives churn),
  `supersede_carry_scope_test.vs`, `test/xfail/vs-temporaries/lazy_seq_in_loop_unit_test.vs` (flips green at U3);
- _the REPL_: `src/repl/test/lazy_test.vs`, `print_test.vs`, `output_test.vs`;
- _the hook and the parallel shapes_: `test/vs/auto_par_fuse_test.vs:43-57` (its "inverts when the pipeline lands"
  clause retired at U5: the plain chain never gains a parallel shape), `tl_04a_transducible_classification_test.vs`,
  `fin_u6_semantics_test.vs:60-67` (`pmap` semi-lazy), the `test/xfail/auto-parallel` files (`l06_c2_auto_par_stateful`
  the `=>>` parity pin, unchanged unless decision (d) moves it; `l06_c3_pmap_semi_lazy` flips green; the
  `auto-*-fusion` and `l06_c11_cost_gate` pins retargeted with the retired scaffolding when decision (c) retires the
  hook).

**Operator rulings, 2026-11-22 (ET), answering (a), (b), (c), (g), (g2), (h), (n)** — quoted verbatim where they were
words; the multiple-choice answers named as picked:

- (b) **the new chunk chain** `[items count next]` (picked).
- (c) **retire the hook** (picked): no `->>` macroexpand-time rewrite.
- (a) and (n) **Clojure's, both** (picked): `eduction` re-runs its transducer on every reduce; `re-seq` is a lazy cursor
  over the matcher.
- (g), (g2), (h), answered by correcting the question: _"Your directions somehow forgot that programs never ask to be
  parallelized. That's why it's "auto-par-fuse". It's auto. When you read a program, are you able to tell whether or
  not it is parallelizable? Of course you are. And I've explained to agents 100 times how scanning and optimizing code
  works. Do you not understand how to find code that can be parallized automatically?"_ So: no parallel spelling at
  all — not `fold`, not `^{:combiner}`, not `=>>` as a request. The analyzer proves a reduction splittable (a
  splittable source; every stage and the step pure by `purity-infer` and the `^:pure`/`^:impure` marks; a combiner it
  derives from the accumulation — `+` `*` `max` `min`, set `conj`, order-kept `into`/`concat`, `merge-with` over such an
  op, disjoint `assoc`, count; no order-dependent early exit) and the compiled code decides at RUN TIME, from the
  source's count and the core count, whether to split and at what chunk (the per-element cost against the swap cost).
  (c)'s retirement is of the `->>` macro's guess, not of auto-parallelism: the decision moves to the analyzer's scan of
  every reduction and the run-time split.

**Open operator decisions** (each one answer; the ones a standing ruling answers are closed here, root `CLAUDE.md`
rule 24):

- (a) `eduction`: Clojure's re-run reducible (all three designs) or today's cached view; the eager fn-transducer arm
  goes either way.
- (b) the view's blocks: today's five frame shapes with counted stores, readers untouched, or the new chunk chain
  (about 16 B per element kept, computed).
- (c) the `->>` hook: keep the sequential fusion with `auto-explain`, or retire the whole-program walk.
- (d) `=>>`'s per-chunk `take`: the lane pin as kept, or the engine's split-merge.
- (e) locals clearing, or a rule that a reducing call's cursor takes the head: not in this arc; its own decision.
- (f) `kernel/wasm/lazy.vs`: retire in U6 (gated by `scripts/check-import-dag`) or leave the dormant shape.
- (g) the spelling of a parallel reduce: `fold` (eve's three arities), `^{:combiner f}` (needs an analyzer arm that
  keeps reader metadata on a call-position symbol; VSv1's shape in `cross-thread-contract.md:16-20`), or both; and
  which `=>>` yields, eve's or VS's.
- (g2) the chunk rule: VSv1's `(max 1024 (ceil-div N P))` or eve's measured ten-times-swap sizing.
- (h) closed by D1: the separability mark is `^:pure` / `^:impure` (`docs/auto-par-fuse/README.md:202`); what remains
  is whether the fold reads it at run time or the analyzer proves it.
- (i) `random-sample`: eve's reason stands, _"random-sample's draws leave the order of one generator"_
  (`fold.cljc:26-29`), so sequential is the recommendation; the macro table's par-safe entry (`macros.vs:2662`) is
  the alternative.
- (j) closed by rule 26: `reduced` is a typekey with its tally row, in the one kernel landing; no marker-slot
  fallback.
- (k) chunk width: 32 (the pinned model; VSv1 used 64, `docs/auto-par-fuse/perf-tracking.md:84`) or the
  class-filling 66.
- (l) where this sits against the units in flight: the message of `e000a1ff8` names D10-58..60 (the per-var opt-out
  chain); no ledger in this tree carries them, and root `CLAUDE.md`'s status authorities (`docs/vs-in-vs/CLOSING.md`,
  `.work/status.md`) are absent here, so this document is the ledger it cites; every unit above lands by the same
  procedure, after whatever the operator puts first.
- (m) whether a stream takes a transducer at creation (core.async's `(chan n xf)`): out of this arc unless asked.
- (n) `re-seq`: lazy by a cursor over `re_run`, or kept eager and documented.

## 8. Sources

- Rich Hickey, "A History of Clojure", Proc. ACM Program. Lang. 4, HOPL, Article 71 (June 2020), doi
  10.1145/3386321; quoted from the PDF, §3.3.2, §4.10, §5.
- clojure.org, [Transducers](https://clojure.org/reference/transducers) (reference page).
- [clojure.lang.TransformerIterator](https://github.com/clojure/clojure/blob/master/src/jvm/clojure/lang/TransformerIterator.java);
  [CLJ-1669](https://clojure.atlassian.net/browse/CLJ-1669), "Move LazyTransformer to an iterator strategy, extend
  eduction capabilities" (2015-03-04).
- JUXT, [sequence mapcat](https://www.juxt.pro/blog/sequence-mapcat/): the buffering out-of-memory under `(sequence
  (mapcat f) coll)`; Alex Miller: "Sequences are inherently a 'pull' model and transducers are a 'push' model."
- [Ask Clojure 11132](https://ask.clojure.org/index.php/11132/what-would-transducers-first-clojure-look-like);
  [Pixie stdlib.pxi](https://github.com/pixie-lang/pixie/blob/master/pixie/stdlib.pxi);
  [Hacker News 47823365](https://news.ycombinator.com/item?id=47823365).
- [injest](https://github.com/johnmn3/injest) README; [cgrand/xforms](https://github.com/cgrand/xforms) README;
  [fosskers/cl-transducers](https://github.com/fosskers/cl-transducers) README; [c-cube/iter](https://github.com/c-cube/iter)
  README.
- Kiselyov, Biboudis, Palladinos, Smaragdakis, "Stream Fusion, to Completeness", POPL 2017,
  [arXiv 1612.06668](https://arxiv.org/abs/1612.06668).
- Gill, Launchbury, Peyton Jones, "A short cut to deforestation", FPCA 1993; Coutts, Leshchinskiy, Stewart, "Stream
  Fusion: From Lists to Streams to Nothing at All", ICFP 2007; Steele, "Organizing Functional Code for Parallel
  Execution; or, foldl and foldr Considered Slightly Harmful", ICFP 2009 keynote, doi 10.1145/1596550.1596551.
- This tree: `src/vs/core.vs`, `macros.vs`, `analyzer.vs`, `thread.vs`, `jit_wasm.vs`, `compiler_utils.vs`,
  `host.vs`, `interop.vs`, `cljs/seq.vs`, `src/repl/print.vs`, `src/repl/session.vs`, `kernel/wasm/lazy.vs`,
  `src/vs/kernel/wasm/program_runtime.vs`, `src/vs/kernel/wasm/tally.vs`, `src/vs/kernel/wasm/alloc.vs`, `src/vs/kernel/wasm/hamt.vs`;
  `docs/memory-model.md`, `semantics.md`, `contention-domains.md`, `scaling-solutions-design.md`;
  `src/repl/OUTPUT-CONTROL.md`; `toolchain/prices.tsv`; `test/vs/carry_custody_test.vs`, `pkt_a4_lazy_test.vs`,
  `lazy_seq_test.vs`, `lazy_map_filter_test.vs`, `auto_par_fuse_test.vs`; `test/xfail/vs-temporaries/
  lazy_seq_in_loop_unit_test.vs`, `test/xfail/auto-parallel/`; `docs/auto-par-fuse/README.md`,
  `cross-thread-contract.md`, `phase-5-stateful-split-merge.md`, `perf-tracking.md`,
  `docs/auto-fusion-whole-language-scoping.md`, `docs/port-gap-closure/lanes/L06-auto-parallel.md`,
  `docs/port-gap-analysis/evidence-ten-readers.md` (the 2026-08-06 ruling at `:948`, the metadata probe at `:952`);
  `valuescript@ebbdac9e7:bench/VS-PERF-HISTORY-2026-10.md`; `valuescript@ebbdac9e7:bench/memcost/opcost.vs`; `scripts/check-scaling`,
  `test/perf/scaling_fold.vs`, `toolchain/wasm-threads/mesh.mjs`, `transform.py`.
- The neighbours: `cohost.cljc` (`README.md`, `doc/hosts/PLAN.md`, `doc/REPORT.md`, `src/cohost/shim.cljc`,
  `src/cohost/policy.cljc`); `eve` (`README.md`, `src/eve/thread/fold.cljc`, `src/eve/thread.cljc`,
  `adapters/thread/vs/`, `test/eve/runner/vs_main.vs`).
- The three designs: [`transducers-from-the-ground-up-designs.md`](transducers-from-the-ground-up-designs.md)
  (machine-produced on 2026-11-05 from the brief in this document; unverified except where carried above).

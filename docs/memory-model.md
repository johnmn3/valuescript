# How eve / VS memory works — the model to implement, not to re-derive

Read this before touching anything that frees memory: the allocator, retire, epochs, atoms, a library that "reclaims".
It exists because sessions kept re-deriving a memory model of their own and bolting it on.

**The mechanism (reconciled 2026-10-30, model-migration U0.3; audit G1).** Inside the runtime domain memory is reclaimed
by **THE TALLY** (§THE TALLY, ruled 2026-10-20; `src/vs/kernel/wasm/tally.vs`, eve's `eve:src/eve/tally.cljc`). The writer keeps
holder counts on every write: it holds what it stores and drops what it lets go. A block whose count reaches zero is
only queued on the zero queue, under the epoch. The flush frees it once no pinned reader can reach it, and only if its
count is still zero. A lost CAS frees what it allocated that no holder took (its allocation log). A free reclaims the
descriptor and forgets the blob. VSv1's walk (`collectRetireOffsets`, §THE WALK) is the history the model came from.
What survives of it is the frame-local positional diff: a frame's own last-use frees (mode 2, only of a block no holder
counts) and its census. One mechanism decides what a write frees: the tally.

The rulings the model was first written under, 2026-10-17 (ET), verbatim — dated history: inside the runtime domain the
tally superseded the walk on 2026-10-20 ("you have to tally it", §THE TALLY):

> "We reclaim descriptors immediately after updating an object. We leave the blobs and forget them. You'll have to
> read the VSv1 way, if you forgot, to know how to do it right in VSv2"

> "If VSv2 is broken, VSv1 is the working example that shows how it can work correctly."

> "You need to update all the docs so that you stop forgetting how eve/VS _actually_ works. It's different. We need to
> stop forgetting that and bolting on non-compatible solutions."

> "You have to replicate the _exact_ walk. That is core to the whole algorithm. That's what makes it fast, is the
> efficiency of the walk and how it is cooperative with other threads without coordination. It's tuned for a specific
> behavior."

The sources are eve's own documentation (eve's `doc/architecture.md` "Reclamation",
eve's `doc/internals.md` "Reclamation (summary)") and VSv1's implementation — the JavaScript runtime, read in atom.broker at
`1b37d45e:src/vs/core.js` and `bb18e8e35^:vs/src/vs/eve/*.js` (the eve memory model as VSv1 last ran it). Every claim
below cites the line it was read from; read them, do not paraphrase them.

The frame this model sits inside — the atom as a contention domain, what may
cross its boundary, and why counting or registering holders is the tell that
the boundary has gone porous — is
[`contention-domains.md`](contention-domains.md)
(directions of Oct 13–18 2026). Read it alongside this page; the
divergence table below predates those rulings.

## The model

1. **Values are trees of blocks; an update path-copies.** A collection is a root and nodes (HAMT bitmap / collision
   nodes, vector trie nodes, list cells). A value small enough lives inline in its node's 256-byte slot (VSv1
   `eve/serial.js:312-390@bb18e8e35^`: int32, float64, short string); anything else is its own block, referenced by a
   256-byte ExtCID. Updating makes a new root and copies the path to the change; everything else is shared by offset.
2. **A reader pins an epoch.** `deref` and a swap's read pin the current epoch before walking the tree and unpin
   after (VSv1 `core.js:3704-3714@1b37d45e`; `eve/epoch.js:194-209@bb18e8e35^`; a ring of per-epoch reader counts, no
   per-worker slots — `epoch.js:1-17`).
3. **A committed write reclaims what it superseded, at the write — by the tally.** The atom's slot holds the new value
   before the CAS publishes it; a won CAS advances the epoch exactly once and drops the version it replaced, which
   queues whatever that drop brings to zero; the write's flush is gated (it frees what is two epochs behind and never
   moves the epoch) — `kcas` / `kwrite` / `$aretire` (`program_runtime.vs`), eve's `swap-attempt!` (`eve:src/eve/atom.cljc`).
   Nothing else decides what a write frees: no scan of the new value, no reachability question. _History:_ VSv1's `swap!`
   (`core.js:3931-4050@1b37d45e`) decided the same by THE WALK — pin, read, apply, validate, CAS; on success bump the
   epoch, then, **while still pinned, both trees live**, `collectRetireOffsets` over (old root, new root), queue
   `{offsets, epoch}`, unpin, flush.
4. **The flush frees by time, and the tally by count.** Entries stamped below the minimum pinned epoch − 2 are freed
   (`_tryFlushRetires`, `core.js:3762-3790@1b37d45e`; the margin covers the window between the scan and the free); a
   sweep tick runs every `SWEEP_INTERVAL` swaps (`core.js:3813-3822`). Under the tally the flush frees only a block whose
   count is still zero (§THE TALLY: the still-zero check), and only then drops its children.
5. **A lost CAS frees what it allocated and no holder took — its allocation log.** "Freed when the CAS loses, forgotten
   when it wins" (eve's `eve:src/eve/deftype_proto/alloc.cljc` LoggingSlabIO; eve's `swap-attempt!` → `free-unheld!`). In the
   VS kernel the unit is the scope's log: `kcas` / `kwrite` release the lost candidate into the thread's innermost scope
   (`tally_release v 0`), whose toss frees it if no holder took it; nothing outside `tally.vs` opens a per-attempt log
   today. Never the walk with old and new exchanged, which names blocks another atom holds (audit G7). _History:_ VSv1
   freed the unpublished tree at once by that exchanged walk (`_retireNewTree`, mode `'free'`,
   `core.js:4091-4098@1b37d45e`).
6. **Freeing reclaims the descriptor and forgets the blob.** A free clears the block's bitmap bit or merges its
   class-15 descriptor (a foreign thread's block goes onto its page's return queue with one atomic add —
   `eve/thread_alloc.js:317-345@bb18e8e35^`); the bytes stay exactly as they were. Nothing is zeroed; the next owner of
   the block overwrites every field it uses — the builder initialises every field it reads (§THE TALLY, Act 1's second
   rule).

## THE WALK — as VSv1 ran it, and what survives of it

**What survives of it** (`src/vs/kernel/wasm/retire.vs`, since the tally landed): the frame-local positional diff. It makes the
same old-vs-new comparison by offset and has three modes:

- **mode 2 — a frame's own last use frees at once.** The analyzer's `rt-drop-own` / `rt-supersede`,
  `retire_tree_diff_free` and `retire_drop_nodes` free a block only when no holder counts it (`tally_count` −1,
  `retire.vs:270`). A counted block is its holders', never the diff's. The kstat rows' receipts follow the same rule:
  `rt-kstat-free` frees a receipt only when no holder counts it (program_runtime.vs, 2026-12-05 — before, the
  working-set policy's `rt-kstat-adopted` receipt, captured by a closure and freed in a `finally`, was freed under its
  binding's count; run from a read row inside a chat01 request the binding's drop landed on the block's next occupant,
  and the request answered 403 or trapped out of bounds, by where the tick fell).
- **mode 1 — the census:** the receipts.
- **mode 0 — candidates:** they go to the tally's queue (`tally_retire`).

The diff decides nothing about a committed write; that is the tally's (model point 3). Below is VSv1's walk as the
2026-10-17 ruling ordered it replicated — the history the model came from, kept with its citations, so that what the
diff still does is read against it:

`collectRetireOffsets(slab, old, new)` (`vs/src/vs/eve/retire.js:618-932@bb18e8e35^`). Not "a positional walk of the
same cost" — this walk: its arms, its order, its guards. In VSv1 it was what made reclamation cheap and let every
thread run it with no coordination: it only READ immutable blocks under the writer's own pin, decided by comparing
offsets, wrote no mark, took no lock and touched no shared state but the output list it returned.

- **Entry** (`:625-632`): old == new → nothing; no old root → nothing; otherwise `_collectDiffAddr`.
- **Shared subtree = same offset, never entered.** Every arm compares the old child's offset with the new child's at
  the same position and stops when they are equal (`blockAddrEqual`, or abs-offset `===` in the kernel-layout arm).
- **Map / set root** (`:795-815`): the old and new root-child pointers; if the new root is a different kind (a HAMT
  demoted to an ArrayMap on dissoc) the descent collects NODE blocks only and leaves the compounds (they are
  re-referenced by the new shape); the old root is pushed last.
- **HAMT bitmap node** (`_collectHamtNodesAddr`, `:883-932`): for each old child (by its hash-slot bit, `_nthSetBit`),
  the new child at the same bit if the new node has it (index by `popcount(newNodeBM & (bit-1))`); recurse when the
  two differ. If the node KIND changed at this position, collect node blocks only (`skipCompounds`). Then the inline
  data values (`_collectDataValuesDiff`, `:859-881`): keyed by hash-slot bit; **a bit that became a CHILD bit in the
  new node is skipped** — the entry moved down on a split and is live there (the `:fn-source` use-after-free guard);
  the same compound at the same bit is shared; otherwise a compound value (a Ref ExtCID) is recursed into
  (`_collectValueIfCompound`, `:848-857` → `_collectDiffAddr`). The old node is pushed after its children.
- **Kernel-layout HAMT** (the knc arm, `:634-793`, ON by default): the same walk over the kernel layout (ExtCID:256 @0,
  type tag @256, child / value as an absolute offset at slot+16): `_collectKncMapDiff` → `_collectKncNodeDiff` →
  `_collectKncDataValuesDiff` with the same split guard; a value is told compound or scalar by the CID word @0 (a
  map root's or a sorted map's), **never** by the tag @256, which is out of bounds for a small value block (the
  dissoc corruption); a scalar value block that changed is a superseded leaf. The value collection is ON by default;
  `VS_KNC_VALUE_RECUR=0` turns it off (node deltas and roots only), and its comment records why the switch exists: a
  value block shared across containers (an accumulator and an atom) is invisible to a single-pair diff, and freeing it
  under one owner left the other's pointers dangling — measured, 805 re-frees in the vs->wat preamble repro
  (`:646-655`).
- **Vector, list, ArrayMap roots and eve leaf nodes** (`:817-822`): the old block itself is pushed.

## What the model does not contain — do not bolt these on

A change to how memory is reclaimed works through THE TALLY and the epoch protocol (and, for a frame's own last use,
the positional diff the tally gates); it does not add another mechanism beside them. In particular none of these is
eve's:

- a reachability scan, mark/sweep or "settle" over a whole value (old, new or a kept version), a visit budget, an
  "inconclusive" outcome, or a deferred, resumable re-scan of one;
- an end-of-unit / end-of-task / end-of-event reclaim driven by journals of births and roots;
- a collector of any kind, an arena, zeroing — or a scratch buffer, but for rule 12's per-thread scratch below.

**No arenas, no scratch buffers — what the rule is and is not (operator, 2026-10-29, 3:20 PM ET, verbatim; root
`CLAUDE.md` rule 12 carries the same block):** _"I'm okay with using some memo tricks that are kept safe per thread. I
just don't want complicated arenas created with semantics that must bleed into the memory model of eve, which
invariably happens... If we keep good acumen to throw away arenas when we're done with them, or other ticks, that keep
things thread safe, I'm okay with it. Many mistakes have been made dirtying eve's memory model with those attempts
though, so we need hard rules about not violating thread safety with these things."_ So: a per-thread scratch (a call
temporary's block, a worklist chunk kept aside) is allowed when it

- (a) is a `ThreadUnsafe…` global of the wasm instance, never shared and never published;
- (b) holds no value and is never reachable from one — no reader, no slot, no count names it;
- (c) is fully overwritten by each use before any read (never zeroed);
- (d) is thrown away by its thread when done, never adopted by the allocator's lifetime rules or the tally's walk.

Anything that needs the tally, the epoch, or a free list to know about it is an arena and is not built.

**The ruling on (d) for a manual-lifetime block (John, 2026-11-25; relayed verbatim by the coordinator at 09:37 ET,
valuescript@ebbdac9e7:specs/fold-fix/cohost-parfuse/cp19-updates.md, "D1 answered by John: yes").** _"The pin-leak patch's per-thread
pin-note block is allowed under rule 12 (d): it is thread-local, named `ThreadUnsafe_RT_PINS_BLK`, never walked by the
tally, and freed by its own thread — the free list seeing it only on its free does not make it an arena (consistent
with John's 24 Nov 15:16 ET arena ruling)."_ So a per-thread scratch may live in an `rt_alloc_manual` block (no log
notes it, never in the tally's walk) that its own thread frees with `free_block_off`, on growth and at the thread's
end (retire.vs, THIS THREAD'S OPEN PINS).

**The rule-12 reading for a compiler-made stats table: the persistent scratch (U2.2, 2026-11-07; U2.2-CHANGES
§1e's ledger line, brief §2.6 — "it is not left implicit").** The F5 aggregation table lives in rule 12's
per-thread scratch, and its shape is Q1's (fastpath RULINGS-2026-11-05, operator, verbatim):

> "I'm thinking we can have "persistent scratches," where the object we're creating outside of eve memory is being
> made in a shape that, should it end up in eve memory, copied in, it's already in the shame it needs to be to quickly
> be allocated and zipped into place.
>
> So, if we need some append log that is multi-thread safe, that could be a certain kind of deftype of a very efficient
> kind, but object it produces doesn't have to be allocated from the main allocator. It could be from an allocator that
> makes throwaway memory. But we'd have to be extra careful to make those threadsafe. But the point is that it should be
> making memory that, if not thrown away, is already in the eve shape."

So the scratch is throwaway memory from a separate allocator, laid out exactly as eve blocks: outside the tally's
and the main allocator's lifetime rules while it is scratch — clauses (a)–(d) above hold of it unchanged — and, if
it escapes, copied in ("allocated and zipped into place") with no reshaping. What crosses out of it is narrow:
**the only word that leaves a `vs.ThreadUnsafePscr/*` row is a boxed-Long handle.** The handle is an ordinary
counted reference — the box is what the tally counts — and a Long is a scalar to the tally: the tally reads no
scalar's contents and holds no opinion about the number inside the box. No scratch address itself ever becomes a
value word (the scratch backstop traps one that reaches a counted store).

**Project ruling — the zero-heap arena (John, 24 Nov 2026, 15:16 ET, verbatim):** _"We can allow it under this
project - the arena must be built according to these semantics. Fully thread local unless made thread safe
explicitly."_ Recorded beside rule 12, whose block stands above unchanged: this ruling allows the arena under
the zero-heap project only, built to those semantics — fully thread-local by default, and thread-safe only
where a site makes it so explicitly.

**Widened — the per-thread arena for non-escaping temporaries (John, 2026-12-06 7:13 PM ET, relayed to the ESC
lane; recorded at `wave8-perf/PLAN.md` §0 and `perf-research/GEOMEAN-LEVERS.md` T1, carried here 2026-12-22).** A
per-thread data stack (`wave8-perf/P4-scopes.md` §3, half (b)) is allowed for temporaries the analyzer's ESC proves
do not escape, freed at scope close. Anything that escapes — a counted store, an atom write, a frame-slot store, a
keeper, a capture, a post to another thread — is promoted first or never placed there; an arena temporary that
escapes is never freed under it. The tagged-immediate refusal stands. Its design is
`valuescript@ebbdac9e7:specs/fold-fix/zeroheap/PROGRESS-zh.md` §"Arena design"; what is built of it is the next
section. See `receipts/2026-12-22-perf-memory-rulings/README.md`.

### THE DATA STACK — the arena as built (2026-12-22)

One 1 MiB region a thread claims on first use (`src/vs/kernel/wasm/thread_word.vs`), a bump pointer, and three rules:

- **A run is one row's.** `tally_ds_run(n)` answers n bytes, and the row that took them gives them back
  (`tally_ds_drop`) before it answers. The run's address is stored in no block, no slot and no scope log, so rule 12's
  (a)–(d) hold of it: the region is `ThreadUnsafe_THW_DS_*`, its taker writes every byte it reads, and the tally, the
  epoch and the free lists never learn of it.
- **A run that cannot be had is a block.** No region, no room, or `VS_U1_OFF=dstack` answers 0; the row then allocates as
  it did before. `(vs.core/rt-ds-hits)` and `(vs.core/rt-ds-misses)` count the two on the calling thread.
- **An address that escapes traps.** The region's first word says `FRGN`, as a scratch run's does, so a counted store,
  hold or region bind that meets one of its addresses reaches the scratch backstop (`eve.vs`). It is never freed under a
  holder. The region is in neither of the allocator's records, the regions that hold no page and the foreign runs
  among them: those are for regions whose first word may be any byte (a large text's, a work buffer's, a mapped file's), and
  this one's never is. Recording it was the first build's mistake. It put the record's test on
  every hold and release, and closed the in-place reads of `nth` and `get` for the whole process (the receipt, §7).

Who takes runs:

- **A literal's items.** A map literal of 4 to 32 pairs, a set literal of 1 to 64 items and a vector literal of 7 to 64
  put their evaluated items in a run and build the collection from it (`rt-ds-lit`, `rt-ds-put`, then `rt-kvmap-ds`,
  `rt-setof-ds` or `rt-vec-ds`). The items were a vector no program ever saw. The run is taken after the last item is
  evaluated. Program code runs while it is held only where a key, or a set's item, is a lazy sequence: its items are
  realized when its key is made. That code's own literals take runs above this one, and a run that a throw leaves behind is
  given back with the next one below it.
- **A key's leaf — the persistent scratch beyond the stats table (John, 2026-11-05).** `assoc`, `dissoc`, `get`,
  `contains?`, `conj` and `disj` need a key's canonical bytes laid out as a string leaf. The leaf is written in a run, in
  eve's shape; the map that keeps the key copies those bytes into its own node, which is the copy on escape. A key that
  is not an integer, a keyword or a short plain string still takes the allocator's leaf.

Number boxes are not in it: `tally_ds_box`, `tally_ds_promote` and `tally_hold_w` exist and are pinned by
`test/vs/dstack_test.vs`, but no frame emits them, because a box may only go there once every store it can reach promotes
it.

### THE ASSOC CHAIN — a write in place without reading a count (2026-12-23)

John, 2026-12-23: "keep all three guarantees … B proceeds only where the compiler can prove a single-owner assoc chain."
The three are: a count of 1 is not proof of one reference; counts and counted bits update atomically; a zero waits out
the two-epoch margin. In-place reuse is therefore decided by the compiler or not at all — never by a block's count at run
time.

The proof is the form. In `(assoc (assoc m k1 v1) k2 v2)`, and between the writes of `(assoc m k1 v1 k2 v2)`, an
answer is only an operand of the next write: it has no name, so no local, closure, collection, atom or thread can hold
it. `analyzer.vs` (ac-\*) turns two or more such writes into one transient, written in place and sealed once
(`core.vs` prog-h-ac-open / -step / -last), as THE LINEAR ACCUMULATOR does for a loop. The transient is an ordinary block of the open
scope's log; its edits, its seal and what a throw leaves behind are the transients' own rules, and the tally sees nothing
new. `m` itself is never written. An answer the program binds to a name ends the chain.

### THE LOW REGIONS — bookkeeping below the data (2026-12-25)

A pair's data lies in region 16 (`src/vs/toolchain/bake.vs` `interned-base`, kept from the frozen pair) and its region
counter starts at 17, so until this change nothing wrote regions 0–15: 16 MiB of every program's memory, counted by a host
that counts linear memory and used by nobody. Regions 1–15 now hold what the kernel claims for itself, before the memory
grows (`src/vs/kernel/wasm/alloc.vs` `claim_low`):

- **Who takes them:** each instance's EH1 region, the region free list, the readers' ring, the zero queue, the page and
  SHA tables, the key ring, the keystream's two regions, the AES table, the crypto stage (one region), and a window
  (`(mmap/reserve! n)`). A claim that does not fit goes on above, as before.
- **Header cell 188 is the top T:** regions 1 to T−1 are free. The bake writes 16; a claim of k lowers T by k in one CAS
  and takes regions T−k to T−1. T never rises, so each region is given out once and is zero when it is, as a fresh one is.
  0 means none: a standalone kernel, whose pages start low, and a slab an older pair saved.
- **No value lies there:** no page, no block, and not the data stack, whose bytes are leaves and number boxes. A region
  that holds one goes above the data. THE LINK finds the string a constant names by the bytes at its address
  (`boot.vs` `lk_leafp`), so it takes no address below region 16; region 0 is given to nobody, so that no code point is
  an address in use.
- **None is given back.** The region free list hands its regions to adopted pages, so a thread's EH1 region below the
  data is marked dead at the thread's end and stays (`eh1_free`): at most the 15 MiB no program used before.

**Not done: the allocator's own pages in what is left of them.** It would save another 3 MiB of a program with twelve
of the regions in use, ten of one with five. A block there has an address between 1,114,112 and 16,842,751, which are
ordinary numbers, and two readers judge a word by what lies at that address: the link's leaf test, and the unboxing of an
index (`program_runtime.vs` `uzp` and the emitter's inline copy). Both are safe today for the numbers a program is likely
to hold because nothing of that shape lies so low. It needs a link that knows its leaves by record rather than by value,
and a proof that no raw number past 65,535 reaches an unboxing, before any page goes there.

## Operator ruling, 2026-11-21 (ET) — allocate nothing, reclaim nothing, on every pathway

Verbatim:

1. _"We want to do that for nearly everything in the heap area, going from io to atom, io to disk, atom to atom, atom
   to disk, and everything in between, we want it to pervasively use that method of allocating nothing and reclaiming
   nothing and only putting in the pathway of execution those dependencies required from the scope of the task in its
   execution."_
2. _"Exactly. If a stream is going from io to disk, disk to io, io to io, or disk to disk, then there's nothing stateful
   and no atoms to get involved and nothing to allocate. Right?"_
3. _"Is there we can do a system of allocationless, reclaimless, transducer window/chunk views over virtual data that
   has no allocation, it's just a logical type, and transduce those? And do that pervasively? We have the TWATWD work
   that got integrated. We want to use the allocationless/reclaimless work done in the 1brc example and do that
   everywhere for io/disk/etc that it can be exploited."_

In this model that is the case the tally already leaves alone: a form the analyzer proves allocates nothing opens no
scope (§THE TALLY, L24), and a window over virtual data that is no block — or rule 12's per-thread scratch, clauses
(a)–(d) — never reaches the tally, the epoch or a free list, so there is nothing to reclaim.

## THE TALLY — the one sanctioned count (ruled 2026-10-20)

The operator ruled `reclaim/atom-domains.md` §4.1 on 2026-10-20: "you have to tally it". Inside the runtime domain
(the whole runtime is ONE atom domain; every vanilla atom belongs to it and shares references with the others, no `$`):

- **Counts are maintained on every write**, by the writer, at store/drop time. A block's count is its number of
  holders (other counted blocks, an atom's slot, a scope). A block stored by a write that did not allocate it gains a
  holder; an in-place store is a write (it releases the old element and holds the new one). Both halves bind a
  linear builder writing into a COUNTED root. vec.vs `vec_conj_lin` holds what it adopts or writes in place
  (`2a03d2d50f`: an adopted leaf held, an element into a counted leaf through `tally_store`, a copied tail and trie
  held). It drops — never raw-frees — the leaf it outgrows and the tail and trie it replaces (`2c94b58c79`). An
  uncounted root (literal construction) keeps the old path, and a block whose count reads −1 is left: a leak, never a
  free (Act 1, U1.2 / U1.5; STATUS 2026-10-30 12:26 AM and 12:36 AM).
- **Deferred release.** A count reaching zero only QUEUES the block on the retire queue under the epoch. A later store
  can take it back. The flush (the epoch gate of model point 4) frees only a block whose count is still zero, and only
  then releases its children (each child that reaches zero is queued at the current epoch, for a reader that reached it
  through another holder). The storer's increment happens while its pin is held.
- **A lost CAS frees its own allocation log** (eve's `LoggingSlabIO`, model point 5's own citation) — never a walk with
  old and new exchanged, which names blocks another atom holds (audit G7). In the VS kernel that log is the innermost
  scope's: the lost candidate is released into it (`tally_release v 0`) and dies at its toss unless a holder took it.
- **Domain-local.** A count never lives on a remotely-owned page: cross-domain bare references do not exist (a foreign
  value is refused at `swap!`; a crossing copies). Counts and counted bits live in a side table beside the blocks,
  never in them, and update atomically.
- **What it is not.** It is not the hold ledger (compiler-emitted, consulted as an oracle at free time — still deleted)
  and not a liveness oracle: the only consult is the flush's still-zero check, which is exact. The cheaper option
  (ii) — counts touched only where VSv1's walk meets a shared block — is rejected on the audit's G1/G2 measurements.

- **A scope's allocations are its atom's state** (2026-10-20, evening: "I think we said that if you see a 'journal' type thing, convert it to a local atom type thing... Just put the journal in an atom and it'll be cross thread safe. And they should merge into the runtime atom if they aren't thrown away, for free."). A scope is an atom of the
  runtime domain; its state holds what it keeps and the record of what it allocated. The toss drops it: a recorded
  block no holder took is freed; a held one stays (merged, for free). Exact: counts decide, nothing is scanned.
  **Every form is a scope (L24, 2026-10-24).** In the compiled frame a loop iteration and a fn body each open a scope
  and close it with their value — the value kept into the parent scope, the form's log released — so a form's
  intermediates live exactly as long as the form (I-1 per form). A form the analyzer proves allocates nothing
  (literals, locals, the unboxed arithmetic of the rung) opens none. **A let opens none** (L24 R6, operator
  2026-10-25: "Scrap the let-scope-atoms"; jit_wasm.vs `w5-sc-open?`): its temporaries are logged by the enclosing fn
  body's or loop iteration's scope and freed at that close. A throw's unwinding leaves the skipped scopes on
  the chain; the catcher's close pops them.

Model points 2, 3 and 5 read with the tally: a pin covers one operation (a read up to the moment its value is held as
a counted reference), not a scope's life; the release decides what a write frees, never a read of the new value's
reach; a lost CAS frees its log. Implementation:, plan `reclaim/atom-domains-plan.md`.

**What the tally needs from the runtime (the implementation's Phase 3, 2026-10-20/21).** A scope's toss frees every
block it logged that no holder took, so every holder that keeps a block past its scope counts:

- **Every container kind is read by the tally.** A FORM block carries the FORM mark ('FORM' @+4, the typekey's
  complement @+8), and the tally reads the slots of the VALUE forms only ('list' 'map ' 'set ' 'strm', the fn objects
  'cst ' 'bxt ' 'afn ' 'bfn ' 'mfn ' 'vfn ', var, namespace, 'vsx ' 'vst '). The analyzer's IR nodes and frames keep raw
  words in their slots, so they are leaves and never freeable (MEASURED: read as references, an IR node's negative
  self-slot id faulted `tl_is_block`, chain p3e, 2,662 of 2,687 gen-1 windows dead). The kernel collections, closures,
  builders, lazy seqs, cons cells, sorted shapes, record type boxes and slab structs are read by kind. A leaf kind a
  program makes per call is read as a leaf: a string, a number box, and the BINARY value (program_runtime.vs `bin_new`,
  a string leaf's layout under the type-CID 'byte'; `tally.vs` `TALLY_BIN_CID_LO`, 2026-12-05 — before, every binary a
  unit's wire encode / decode made was refused and noted unknown: 29,102 blocks and ~2.5 regions a unit kept for the
  run, MEASURED on a 300-entry map's round trip), and the exact numbers (numtower.vs `nt_lit`: BIGINT, RATIO, BIGDEC,
  read by their typekey word alone, `tl_exact_num` — before, a claim gate's signature arithmetic kept ~85,000 blocks a
  committed write, MEASURED on chat01's recorded Durable Object turns). One number box has an edge: the BIGF, the
  compiler's reading of an integer token past a long (program_runtime.vs `int_tok`), names its BIGINT @+24, and the
  tally reads it by the box's mark (`TALLY_BIGF_CID_HI`, 2026-12-25 — before, the reading unit's toss freed the BIGINT
  under the literal, and `9223372036854775808` read whatever took the block).
- **The toss frees only a kind it reads.** It never frees a raw table, an atom, a keyword, a char, a BOOL, a NIL, a var
  or a namespace: those live for the run or are kept. Leak over use-after-free (rule 12).
- **A raw keeper counts.** An intern or cache that hands a block out again holds it for the run (`tally_permanent`: the
  string intern's leaves, the keyword / char / var / namespace table, the box caches, the number intern, the
  reference-key registry, the standard streams), or holds it while it keeps it and releases it on eviction (the
  direct-mapped memos). The registry holds a new row's key. A raw table's own blocks are noted by no log.
- **Release, not drop, at a raw holder.** A raw holder that lets go of a value the program may still hold uncounted (a
  var's replaced root, a binding popped, a replaced meta map, an evicted cache entry) RELEASES it, so the thread's
  scope keeps it first. An in-place store's old value (pstore: an `aset`, a stream slot) is released to THE READ FLOOR
  (`tally.vs` `tl_floor_rel`, bottom 2; 2026-11-22, under the ruling of 2026-11-21 above): every read that hands such a
  slot out uncounted marks the depth it runs at, and old is kept until the toss of the lowest marked depth still open —
  the run's only when that depth is 0 or a worker instance exists. Before, the run kept every overwritten value (~50 B a
  store; `ebbdac9e7:bench/plb2/matmul.vs` 500 trapped on it).
- **A value handed out is kept by the scope it is handed out in** (a deref, the swap protocol's marks): one keep per
  distinct newest value. An atom's committed write drops the version it replaced at once, and the flush frees it unless
  a reader's scope kept it. The flush on the write path is GATED: it frees what is two epochs behind the oldest pinned
  reader and never moves the epoch, so a won CAS advances the epoch exactly once (the key ring's contract; MEASURED
  with an advancing flush there: `kernel_direct_key_ring.py`'s pool never drained). The scope toss's flush advances.
- **No scope open is the run's scope.** A compile, a program's top level and a REPL (whatever runs outside every unit)
  keep what they read by holding each block ONCE (the RUN-KEPT bit) and never let go. They log nothing, since no toss
  would close the log. Only units (tasks, requests) toss, so only units reclaim what they read and allocated: a
  top-level loop that no unit cuts grows. MEASURED without it (chain p3b, gen-0's smoke): the compile verb opens no
  scope, a deref there kept nothing, and the next write's flush freed what the analyzer still read.
- **A growth that lets go of a large block runs the flush.** `rt-arr-resize!` and `rt-lmap-grow!`
  (`program_runtime.vs` `arr_big_flush`, 2026-12-19) let the old block go by the store rule, and when it was past the
  bitmap classes (over 10,240 B, class 15) they run the advancing flush, the toss's own. Nothing is freed differently:
  the block is parked at zero and a flush two epochs on frees it. The batched toss then counted parked blocks, not
  bytes (1,024 before it flushes), and a doubling array parks few blocks and megabytes: without the flush 300 calls of a
  100,000-element loop took 114 fresh regions (MEASURED, pair 3f989171cb966781).
- **Large blocks ask for the flush by their bytes** (2026-12-26, `tally.vs` `tl_big_made`, called where `alloc.vs`
  `coalesc_alloc_in_page` hands out a block). The batched gate counts parked zeros and cannot see what they hold: a long
  array is parked as its small record, and its 983,040-B chunk is reached only by the flush. So each 8 MB of blocks over
  10,240 B a thread takes while it has a zero waiting, its next materialized toss flushes. Nothing is freed early: each
  entry still waits for its epoch.
- **KNOWN LIMIT: a block over 983,040 B is never freed.** `alloc_sized` (`program_runtime.vs`) takes such a block as
  whole regions in one claim, with no page header and so no descriptor (its regions are entered as holding no page,
  `alloc.vs` NO_PAGE_OFF: the bytes at their bases are the block's own): no holder can be counted on it, the tally
  answers "no block" for it, `free_sized` returns at once, and its regions stay claimed until the process ends. Long
  arrays do not reach it (they are cut into chunks of 983,040 B). A string or a byte text over that size does, once per
  value made. A fix needs a header for a run of regions, a descriptor in it, a free list of runs behind the epoch gate,
  and every walk over the regions stepping over a run: work on the allocator itself, not done.
- **A value kept under a block's identity is a side row.** With-meta's map, a promise's cell, a multimethod's state and
  a binding frame's boxes are entries of the count table under the block's key (`tally_side_put` / `tally_side_get`).
  They live exactly as long as the block: its free drops them. ML-13's registry rows remain only for a non-block key.
- **In-place frame stores are invisible.** `frame-set-slot-*` is lowered inline by the emitter, so a long-lived frame
  that a unit fills with blocks the unit allocated would lose them at the unit's toss. The compiler, the one writer of
  frames, runs in no unit. A program that writes frames inside a unit is the open hazard: the store rule belongs in the
  emitter's lowering, a corpus landing.

**Two rules Act 1 paid for** (2026-10-29/30, model-migration Act 1; the plan's Act 1 header; STATUS entries named
below):

- **Compile data is RUN-KEPT at creation.** A block the compile mints and keeps is held once, by its producer, when it
  is made — the run's form: held at creation, never let go. It is never held at its readers' store sites. Three kinds
  of such blocks were kernel-minted for the compile and held by nothing:
  - the boot's frame wrapper: `program/irfn0` in boot.vs `e4_frames`, fixed in `2b9fb3e75d` (STATUS 10-29 8:00 PM);
  - the stage-4 pre-pass's IR lists: `$ppblk`, `bf6a34c639` (9:16 PM);
  - its IRFn meta maps and closedOver vectors: `$ppmeta`, `db79ddaa5e` (10:19 PM).

  They were harmless while the emitter ran unscoped. They were fatal under L24's per-form scopes: the scoped emitter's
  first read kept such a block into a scope, the toss freed it under the compile, and the next allocation reused it
  (the non-uni env, `type 0`, INVALID modules). The fix holds each block once, in its producer (operator's ruling,
  composed in `123876e3b5`; STATUS, the composition entry headed 2026-10-30 10:49 PM). `$co_add`'s in-place vector,
  which no producer holds, is the one store-site hold. The ruling's reason, as quoted there: "these are compile-time
  blocks minted by code that runs in no unit; the memory model's form for that is RUN-KEPT, held once at creation and
  never let go." Dropping such a block when nothing memoized references it is U2.4's (the long-lived session); it is not
  built.
- **The builder initialises every field it reads.** boot.vs `core_main` filled its staging block only to `stg+4095`,
  while `pairlink` / `$link` read `stg+4100`–`4164`. In a derived core the block's stale bytes (`"lazy"` at `stg+4124`)
  became a module path, and the link exited 95. The fix, `c3aa898ddf` (STATUS 2026-10-30 2:49 AM), makes the fill cover
  every field the link reads. That is rule 12's "never zero on reuse — fix the builder" in its exact form. A reused
  block comes back with its old bytes, and the code that builds in it writes every field it will read. A field whose
  first value is 0 is written 0 by that code, which is initialisation, not a zeroing of the block. Not a free either,
  so RUN-KEPT did not apply: nothing ever released `stg`.

**Deleted with it from the kernel** (`retire.vs` 4,084 → 1,000 lines; 21 header-map rows in 664–760 retired): the reachability
scan and its settle, the deferred retirement queue, the unit journals and the unit-end scan, the hold ledger and its
QUEUED mark, the escape mark, the mode-0 retired list and its sweep, and the owned-blob value arm. The positional diff
stays, for a frame's own last-use frees (mode 2) and its census; its mode-0 candidates go to the tally's queue
(`tally_retire`) when uncounted, and its mode-2 frees skip a block a holder counts (2026-10-26, the eval_ir fix: the
analyzer's `rt-supersede` freed a loop's superseded accumulator at once while the L24 carry scope still held it —
`retire.vs` rt_emit; a counted block is its holders', never the diff's).

## Where VSv2 diverged (measured 2026-10-17) — what THE TALLY replaced

These were the kernel's mechanisms on main in mid-October (`src/vs/kernel/wasm/retire.vs`, `program_runtime.vs`
`$aretire`). **atom-domain Phase 3 Units A and B (2026-10-20/21) deleted every row below but the frame-data row, and
THE TALLY replaced them:** the settle scan, the deferred queue, the escape mark, the unknown-fn veto (every committed
write now drops the version it replaced), the hold ledger, the unit-end reclaim and the owned-blob rule.

Read on this tree, 2026-10-30:

- `$aretire` is `tally_flush_gated` alone.
- `kcas` / `kwrite` hold the new value before the CAS and drop the old one on a win.
- The ledger's receipt row `rt-kstat-ledger` stays, every field 0.
- `RT_SCAN_BUDGET` appears in no kernel source.

The rows are kept as the history of what the tally replaced. The frame-data row's model column is L24's scope per form.

| VSv2 on 2026-10-17                                                                                                                                                                                                                               | the model as written then (history; the frame-data row's answer is L24)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                |
| ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `retire_tree_diff_keep` diffs positionally, then `rt_settle` scans the new value and the escape mark's version for reachability (32,768 visits; past them the write retires nothing — L04 work doc M4, `test/xfail/retirement-epochs/README.md`) | the walk alone decides (§THE WALK)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     |
| the deferred retirement queue / frontier mode (`99bbedc5b`) resumes that scan past its budget                                                                                                                                                    | no scan to resume                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      |
| an escape mark per atom: a write whose old version is the mark retires nothing; `deref` marks instead of pinning (gap RE-3)                                                                                                                      | readers pin an epoch (model 2); the write always reclaims (model 3)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    |
| a `swap!` whose fn the protocol does not know (any closure, `partial`, `merge`, `into`) retires nothing (`semantics.md` "Atoms")                                                                                                                 | every committed write runs the walk (model 3)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          |
| the hold ledger counts holders of stored values (2026-10-12, "in VSv2, all 'places' are atoms")                                                                                                                                                  | — closed 2026-10-18 (D2 + the atom-boundary rule): the ledger and the walk do not compose; the ledger is deleted at the flip, nothing count-based replaces it, and cross-atom holding rests on the boundary rule instead (see contention-domains.md). **SUPERSEDED inside the runtime domain, 2026-10-20** (§4.1 of `reclaim/atom-domains.md` RULED, operator: "you have to tally it"): the ledger is still deleted, and THE TALLY (the section above) replaces it there — writer-maintained holder counts with deferred release. Across domains the 2026-10-18 text stands                                                            |
| a value a frame binds, passes or drops (the runtime atom's frame data, ruling 2026-10-13) is never reclaimed while the program runs (L21 RE-14 / TMP-1)                                                                                          | **L24 (2026-10-24): a scope per form.** In the uni frame every loop iteration and fn body opens a scope (`r.so`; a let opens none since L24 R6, 2026-10-25) and closes it with its value (`r.sc`: the value kept into the parent, the log released) unless the analyzer proves the form allocates nothing; frame data lives exactly as long as its form. A let binding and a call's argument take no hold (the scope keeps them); a loop's carried offsets are held at the recur and released at the next (the one hold a throw's unwinding still skips — `valuescript@ebbdac9e7:spike/l24/q11_loop_throw.vs` measures it). The rows:. | a write to that position reclaims what it superseded by the walk — but the walk is single-pair (`VS_KNC_VALUE_RECUR`'s 805 re-frees), so which holder vetoes a block two positions share was the ledger/walk composition question (L21 §C3), closed with the row above by D2 (2026-10-18) |
| the unit-end reclaim (C16–C18, `e460e56ea`): birth and roots journals, a settle scan at a unit's end                                                                                                                                             | not in the model                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                       |
| value blocks are released only under the owned-blob rule, after the settle                                                                                                                                                                       | the walk reaches inline values and compound values positionally (with the split guard)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 |

Measured on Veil's page (docs/code-editor/veil-memory.md): with the landed core every size class stays 95–100% live
— nothing an event builds is freed — and a single atom write keeps its path copy (`valuescript@ebbdac9e7:bench/memcost/dombench.vs`:
a `swap!` of one record into a 500-entry map, with a closure as its fn, keeps ~21 KB).

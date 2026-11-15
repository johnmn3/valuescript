# Atom domains — the reclamation design, written against the spike's results

> **Status (2026-10-20, evening): §4.1 RULED — option (i), every-write counting with deferred release.** The operator
> (Oct 20 2026): "you have to tally it". Counts are maintained on EVERY write, writer-maintained at store/drop time,
> domain-local, with deferred release: a count reaching zero only queues the block; a later store can take it back; the
> flush frees only blocks still at zero, and only then releases their children. The cheaper shared-subtree-roots-only
> design (option ii) is REJECTED on the audit's measurements (`vs/spike/atom-domain/gaps-results-2026-10-20.txt`: G1, a
> value moved between atoms, is a use-after-free under (ii) even with counts; G2, a value moved between keys of one
> atom, is freed by the walk alone). Implementation: `atom-domain-impl` (plan of record
> `atom-domains-plan.md`, rev 2). The unit-end journal reclaim (`PROCEDURES.md` S7) stays live until that
> implementation's scopes replace it.
>
> **Implementation status (2026-10-21):** Phases 1–3 are built. A scope is an atom
> whose state logs what it allocated (2026-10-20, 6:36 PM ET: "Just put the journal in an atom and it'll be
> cross thread safe"). The toss frees what no holder took. No scope open is the run's scope, which never tosses. ML-13's
> side tables are count-table side rows. On the branch, S7's journals, the settle scan, the deferred queue, the escape
> mark and the hold ledger are deleted from the kernel (`retire.vs` 4,084 → 1,000 lines). The runtime's contract is
> `../memory-model.md` §THE TALLY. Main still runs S7 until the branch
> lands.
>
> *Earlier status (kept for the record):* a proposal for the ruling, backed by a spike; nothing built in the
> kernel. The evidence is `vs/spike/atom-domain/` (`spike.py`, its `README.md`, and `results-2026-10-20.txt`: 9/9 PASS
> over the real kernel `a1f6d508`, both with the write-time diff and with `--counting`). Read `../memory-model.md` and
> `../contention-domains.md` first.

## 0. The design, in the operator's words

- "kernel atoms gain a domain (domain-state, slot atoms, one domain epoch with its retire queue, eve's atom.cljc
  MmapAtomDomain as the reference shape), a form scope becomes an atom inside the runtime domain, promotion is adoption
  of the reference with no copy."
- "The whole runtime should be one 'atom domain' and all vanilla 'atoms' a user makes at runtime … belong to that
  runtime domain. So they'll share references between each other and will not need to use `$` to rematerialize the data
  between atoms of the same domain."
- "atoms made within the runtime domain do not need to wrap their derefs in `$` since it's okay to leak references
  from runtime atoms out into the runtime, because the runtime shares all the same references and they don't
  accumulate."
- On sharing (2:20 PM ET): "we'll need the 'used' label on the descriptor for a blob to say 'used by how many,' which
  would allow us to inc and dec that counter every time a different atom 'uses' a thing in a data structure. Then we
  can dec it and only free it when it's zero." Then, of the spike arm that tests it: "Yes, this impl should pass that
  test case."

The reference shape is eve `atom.cljc`:
- a domain state (root header, worker slots, atom slots, one epoch, a retire queue `[{:offsets :epoch}]`, pins);
- `swap!` refusing a value from another domain;
- the retire set as the structural difference old → new, nested collections diffed at their keys, orphans freed minus
  the new value's reach;
- a flush freeing entries no pinned reader can see.

## 1. The mechanism the spike proved

| piece | the rule | spike evidence | the kernel implementation that does it |
|---|---|---|---|
| **domain state** | one block per domain holds its id, **its epoch**, its reader pins and its slot count. The runtime is one domain | every test runs in one; T3 runs two | a domain-state block named from a region-0 cell (`header-map.vs`). The runtime domain's epoch and retire queue are today's global ones (`retire.vs` `RETIRE_EPOCH_OFF`, the retired list at cells 664/668), renamed, not duplicated |
| **slot atoms** | every atom is a slot of its domain | — | `program_runtime.vs` `katom` registers the atom in its domain's slot table (eve: 256 atom slots in the root) |
| **owners** | every slot atom and every scope allocates under its own **owner id**, which is the allocator id. A block's owner is its page's owner: no per-block word, no journal | T1–T8 (`rt_kstat_page_owner`) | `alloc.vs`: `alloc_set_current_thread_id` already selects an owner's pages. A scope's open and a swap's attempt switch it, and the close and the attempt's end restore it. A domain owns a range of ids |
| **the write-time diff** | a committed write retires old-minus-new: VSv1's positional walk over the nodes (each old child paired with the new child at the same bit), plus eve's value arm. A replaced value block is retired, a path-copied nested value is diffed at its key, an orphaned value is retired minus the new value's reach. **Only blocks the writing atom owns are retired.** Each write advances the domain epoch | T2 (0 of 1,890 leftovers stay), T4 ML-10 (120 scopes of map writes stay whole), T8 | `retire.vs` `rt_run`: the positional diff it has, plus VSv1's value recursion (memory-model.md divergence row 8, "value blocks are released only under the owned-blob rule"), plus the owner filter. `rt_settle` and the deferred queue go (S3, S4) |
| **free as the owner** | a retired block is freed as its page's owner, once no pin is at or below its epoch | found by the spike: a free under another id goes to the owner's remote queue and stays allocated | `retire.vs` `retire_sweep` frees through `alloc_kstat_free_as` (owner-local), or drains the owner's remote queue |
| **scope = an atom in the runtime domain** | a scope (a top-level form, a task, a request, a REPL input, a compile form) is a slot atom whose state is its temporaries. It **pins the domain epoch from open to toss** | T2, T6, T7 | `program_runtime.vs` `pm_unit_begin` / `pm_unit_end` (callers unchanged: `task-run!`, the form-end hook, `serve`, the REPL): open a scope atom with a new owner and pin; at the end, toss and unpin. `retire.vs` `unit_push` / `unit_close` / `rt_unit_scan` and the journals go |
| **promotion = adoption** | the parent stores the scope's reference (**no copy**). At the toss the scope's owner is forwarded to the adopter: O(1) | T1: **2 blocks** allocated for results of 1,304 / 12,316 / 39,082 blocks; the adopter holds the scope's own offsets | an owner-forward table in the domain state. The parent's write of the reference is a plain swap marked as an adoption |
| **toss** | a write of the scope to just its adopted entries (the diff reclaims the leftovers under the domain epoch), then the scope's own root and nodes retire shallowly | T2, T8 | the scope close (above) |
| **foreign refusal** | `swap!` refuses, loudly, a value whose root another domain owns | T3: `swap!: value allocated in atom domain 4 (foreign); the atom is in domain 3 (runtime)`; the atom unchanged | `program_runtime.vs` `kcas` (or core.vs's `prog-h-state-*` before `runtime_cas_BANG`): the domain of the new root's owner against the atom's |
| **pins, not marks** | a hand-out (a deref, a swap fn's argument) is protected by the epoch its scope pinned. Every write retires | T6 (a second thread's pin), T7 (a deref held across its source's write: ML-2's shape) | `kderef` pins for the scope instead of marking; `$aretire`'s `(when (not= old m) …)` skip and every `rt-atom-mark!` go (S2) |
| **tables and caches have owners** | a permanent table's insert allocates under the table's owner; the box cache mints under the cache's owner | T4 ML-1b, and its control: a scope-owned insert IS retired by the toss; T4 ML-1a | the sites that take `unit_journal_hold` today switch the allocator id to the table's owner instead (`string.vs` `string_intern`, `program_runtime.vs` `tab_intern` / `nintern` / `ch_intern` / fnval / streams, `kmap.vs`, `sstruct.vs`); the box cache's `cbox_i32` / `f733` / `fa2dblbits` likewise |
| **atoms a scope makes** | they allocate under the scope's owner; an atom block reaches its current value, so dropping it at the toss takes its whole tree | T8: **0 of 760** blocks of 19 dropped atoms stay; the adopted atom is whole | `katom` takes the current owner. Promoting an atom handle adopts it (its owner is forwarded) |
| **reference counts** (the operator's sharing design) | a block's count is its number of holders: other blocks, and an atom's slot. A block with one holder has no entry, so the table holds only shared blocks. A commit counts the references of the blocks it created; a dropped reference decrements; a block at zero is queued with the domain epoch and its own references are dropped in turn; a block still held stops the walk. Owners decide only what is never freed (tables, caches) and which domain a value is in | T5 arm c: b stores a's map, both write inside it, a drops its copy and b's map is whole with b's write; after b drops it, **all 143** blocks have been freed; 0 double frees. T9: on an unshared atom, counts free **exactly** what the diff frees, write by write (1,053 blocks over 200 writes), at **70.4 incs and 70.4 decs a write** (10,000 entries), with 0 table entries afterwards. All of T1–T8 also pass with every domain counting | a side table beside the blocks (rule 12: never in them), updated atomically so another thread's write can share the block; a counted bit per block, out of band like the allocation bitmap (the spike's `published` set). `retire.vs` `rt_run` becomes the release walk |

## 2. The nine strategies under atom domains

| id | today | under atom domains | evidence |
|---|---|---|---|
| S1 | the positional diff at a write | **stays**, gains VSv1's value arm and the owner filter | T2, T4, T8 |
| S2 | the escape mark | **gone**: scope pins protect hand-outs, and every write retires | T6, T7 |
| S3 | the settle scan | **gone**: ownership decides what one atom's write may free; eve's orphan rule reads the new value only when a write drops a nested value | T2, T4 |
| S4 | the deferred queue | **gone** with S3 | — |
| S5 | the epoch pins and the min-safe free | **stays**: the domain epoch, now also every scope's pin | T6, T7 |
| S6 | the hold ledger | **replaced** by the reference counts, which count each block's holders in a side table (§4.1) | T4, T5, T8, T9 |
| S7 | the unit-end journal scan | **replaced** by the scope atom and its toss | T2, T4 ML-9 / ML-10, T8 |
| S8 | the owned-blob rule and write windows | **gone**: a big string is a value its owner's write retires | — (not exercised: class-15 strings) |
| S9 | the bounds | the journals and the frontier go; the retired list and the pins stay; the owner-forward table and the owner-id range need bounds that count their refusals | — |

## 3. The failures this work measured, under atom domains

| failure | spike test | result |
|---|---|---|
| ML-1a cached boxes released under the cache | T4 | gone: the cache owns its boxes |
| ML-1b intern / registry inserts released | T4 and its control | gone with the table-owner rule; the control reproduces the hole without it |
| ML-9 a form's locals released at its task's end | T4 | gone: a task scope frees only what it owns |
| ML-10 stale journal lives | T4 (the mapwrites shape over 120 scopes) | gone: no journal |
| ML-11 no walker arm (structs, records) | T4 (five slab structs and their ref fields reclaimed) | the arms move into the write-time diff. Records were not built kernel-direct; batch 3's language-level arm covers them |
| ML-2 / ML-3 the escape mark (UAF / skipped retires) | T7 | gone: pins, and every write retires |
| ML-12 a dead atom's value held forever | T8 | gone: scope-made atoms go with the scope |
| ML-15 the unit scan giving up | — | gone with S7 |
| ML-16 in-place stores the journal never saw | — | an in-place store into a long-lived block becomes a write of an atom in the runtime domain (adoption) |
| ML-13 identity side tables | — | a side-table row for a scope's value lives in the scope and goes with it (not exercised) |

## 4. Open — for the ruling

1. **Long-lived atoms sharing a reference (T5): answered by the operator's reference counts, measured.** Under "they'll
   share references between each other", atom `b` may store a value atom `a` holds. Measured on the three arms:
   - **the write-time diff alone**: when `a` drops the value, `a`'s write frees it under `b`. b's map reads wrong;
   - **a share mark** (a stored reference another owner holds is marked shared; the owner's write skips it): no
     use-after-free, but after both atoms drop it all 133 blocks stay allocated. A leak;
   - **reference counts**: no use-after-free even with both atoms writing inside the shared map, and 0 of 143 blocks
     left once both drop it.

   **RULED (2026-10-20): (i).** "you have to tally it." Every write keeps the counts up, at store/drop
   time, inside the domain, with deferred release (a zero queues; a store takes it back; the flush frees only a block
   still at zero and only then releases its children). (ii) is rejected on G1/G2. This is not the banned counter: the
   ban is on the compiler-emitted hold ledger and on any count used as a liveness oracle; a count here is a holder
   tally kept by the writer, and it never lives on a remotely-owned page (cross-domain bare references do not exist:
   foreign values are refused, crossings copy). The text below is the question as it was put.

   What is left to rule is where the counts are kept up, because the two choices differ in cost and in rule 12's walk:
   - **(i) every write counts** (the spike's `--counting`, measured). The release walk replaces VSv1's positional
     pairing: a child both versions share has two holders while the write runs, so the old version's walk stops at it.
     It frees exactly what the diff frees (T9), but every write does count work: 70.4 increments and 70.4 decrements a
     write into a 10,000-entry map, entries made and removed again within the write;
   - **(ii) the walk stays VSv1's and counts are touched only where it meets a shared block.** The positional walk runs
     as today. A block with a count above one is decremented instead of freed and not entered, and a write whose path
     passes through such a block gives each child its path copy reuses one more holder. A write nothing shares does no
     count work beyond one lookup per block the walk visits. **Not measured.** It keeps rule 12's walk exactly.

   **RULED (2026-10-20, evening) — a scope's allocations are its atom's state.** "I think we said that if you see a 'journal' type thing, convert it to a local atom type thing... Just put the journal in an atom and it'll be cross thread safe. And they should merge into the runtime atom if they aren't thrown away, for free." So a scope
   atom's state holds, beside what it keeps, the record of the blocks allocated while it is the innermost scope; the
   toss drops the scope atom, and the counts release its state: a recorded block that no holder took is freed, one a
   holder took stays where it was stored (merged, no copy). An entry whose block was freed meanwhile is never acted on
   (a per-block recorded bit, cleared on every free). This answers the design point the implementation stopped on
   (measured by I-1).

   This also meets memory-model.md's divergence row on the hold ledger, closed on 2026-10-18 (D2) with "nothing
   count-based replaces it, and cross-atom holding rests on the boundary rule". The operator's 2026-10-20 design
   replaces the boundary rule inside the runtime domain with shared references, and adds counts. That row changes
   with the ruling. D2's reason was that "the walk is single-pair", so two positions sharing a block re-freed it. The
   counts are what tell the walk a block has a second holder: 0 double frees in T5 and T9.

   Scopes need no counts: their promotion is a move, and a deref is covered by the scope's pin.
2. **Form temporaries into the scope atom.** The spike put each temporary into its scope's state by hand. In the
   language the compiler must: a form's frame data lives in its scope atom (2026-10-13 on the
   runtime atom's frame data). A block a scope allocates that is in neither its state nor an adopted value is not
   reclaimed by the toss.
3. **Kernel completeness.** The spike leaves a list for the kernel implementation:
   - collision nodes, vectors, lists, sorted maps and class-15 strings in the diff's value arm;
   - several writers on one atom (eve's `swap-attempt!`: the CAS loop under the domain pin);
   - the queue, the slot list, the forward table, the count table and the counted bits slab-resident, with the
     counts updated atomically;
   - an O(diff) value arm (the spike's reads every entry).

## 5. Order of the kernel work, once ruled

1. **Owner ids and free-as-owner.** The scope's and the swap's owner switch in `alloc.vs` / `program_runtime.vs`; the
   tables and caches under their owners. Measured with the spike's T4 ported to a kernel-direct rig.
2. **The write-time diff with the value arm, the owner filter, the domain epoch and the queue.** This replaces S1's
   settle half, S3, S4, S6 and S8. Measured with T2, T8 and the soak harness's write shapes (`a_*`, `b_*`, `c_*`): each
   FLAT or explained.
3. **Scopes at the unit boundaries, with pins.** This replaces S2 and S7. Measured with T6, T7, the form-local probe,
   and the soak harness's temporary shapes (`control`, `d_*`).
4. **The compiler's frame data in the scope atom** (§4.2). Measured with the soak harness's `d_one_unit_loop`-style
   shapes and the REPL shape.
5. **The ruling on §4.1** (counts on every write, or only where VSv1's walk meets a shared block), and the
   memory-model.md row it changes, before any of it lands. Under (ii), step 2 adds the count lookup to the walk; under
   (i), step 2 is the release walk with the counts' side table.

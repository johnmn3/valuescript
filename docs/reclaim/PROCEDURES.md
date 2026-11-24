# Reclaim procedures — the leak-avoidance playbook

> Read [`../memory-model.md`](../memory-model.md) and [`../contention-domains.md`](../contention-domains.md) first.
> The model is eve's: VSv1's exact walk at the write, epoch-pinned readers, an epoch-gated free, a lost CAS freeing
> its own tree. The kernel today runs nine strategies, several of them the model's divergences (the settle scan, the
> unit-end journals, the escape mark, the hold ledger). This page catalogs what runs **now**, so a hunt can name which
> strategy owns a given temporary — it is not a license to extend a divergence. A fix lands at the **holding site**
> (the code that keeps a head alive or never hands its old value to a retire), never as a wider scan, a bigger budget
> or a new collector.

> **Where S7 is heading (2026-10-20).** Every use-after-free the memory-leak-hunt work measured came from S7 — the
> unit-end journal reclaim — guessing liveness from outside the atoms that hold it; §4.4–4.4d are the holding actions
> that made it safe to measure, not a design to extend. The operator's design is ATOM DOMAINS:
>
> - the runtime is one domain whose atoms share references;
> - a form scope is an atom in it, pinning the domain epoch, and its toss reclaims its leftovers through the write-time
>   diff;
> - promotion adopts the reference with no copy;
> - a foreign-domain value is refused;
> - every block has an owner (its page's allocator id), and only the owner's write retires it.
>
> A kernel-direct spike passed 9/9 (`vs/spike/atom-domain/`), both with the write-time diff and with the operator's
> reference counts for atoms that share a value. The design is written against it in `atom-domains.md`, which maps
> every strategy below onto it. Not built in the kernel; S7 stays until the replacement is proven there.

Written by the memory-leak-hunt work (2026-10-20, base `06a0d1608b`); every number below is from that work's soaks
unless it cites another source.

## 1. The strategy catalog

Each strategy names its source, what it reclaims, how it fails, and the counter that says it failed. "Fails safe"
means leak over use-after-free: the failure leaves blocks allocated and counts it.

| id | strategy                                       | source                                                                                                                                                                                                                                                                     | reclaims                                                                                                                           | fails safe when …                                                                                                                                                                                                                                                                                                                                          | its counter                                                                                                                           |
| -- | ---------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------- |
| S1 | positional tree diff at the write              | `retire.vs` `rt_run_body` / `retire_tree_diff_keep` (:2374, :2451), called by `program_runtime.vs` `aretire` (:20474)                                                                                                                                                      | the node blocks of the atom's OWN old version that the new version does not share (VALUE OWNERSHIP: value blocks only under S8)    | the write path never calls `rt-atom-retire!` (a write is `rt-atom-write!` + `rt-atom-retire!`, two exports — a `kwrite` alone retires nothing)                                                                                                                                                                                                             | none — an omission is silent; find it by a soak                                                                                       |
| S2 | escape mark                                    | atom slot @284; `aretire` reads it; core.vs family STATE writes it (`rt-atom-mark!`, f1173 :23736)                                                                                                                                                                         | protects a hand-out (deref, swap! value, watch, reset!, CAS, `atom`) from S1: the marked version's reach is the retire's keep      | the old version IS the mark: `aretire` skips the retire altogether (`(when (not= old m) …)`) — the "read, then write" shape retires nothing                                                                                                                                                                                                                | `refused` (retire_counters #9) counts only class-15 refusals; the skip itself has no counter                                          |
| S3 | settle scan                                    | `retire.vs` `rt_settle` (:1963), budget `RT_SCAN_BUDGET` 32,768 visits (:533), depth 4,096                                                                                                                                                                                 | decides which S1 candidates the new value or the kept version still reach                                                          | the budget runs out (SOFT → S4) or the scan meets a block it cannot read / the depth cap (HARD → dropped: the write releases nothing)                                                                                                                                                                                                                      | `retire_diff_stats` receipt field `inconclusive`; DQ `dropped`                                                                        |
| S4 | deferred repay queue                           | `retire.vs` `rt_dq_*` (:2044–2345); paced 1 step a retire (+8 past 8 jobs), 1 a sweep, 32 a unit close                                                                                                                                                                     | resumes a SOFT-inconclusive settle as a budgeted descent; while any job is pending every later settle enqueues instead of scanning | a HARD stop inside the descent, a frontier past 262,144 items, a hold the ledger cannot take                                                                                                                                                                                                                                                               | header cells 740 (len), 744 (enq), 748 (done), **752 (dropped)**, 756 (steps), 760 (visits)                                           |
| S5 | epoch reader pins + min-safe free              | `retire.vs` ring (262,144 slots), `retire_begin_read` / `retire_min_safe_epoch` / `retire_sweep` (:4143)                                                                                                                                                                   | frees retired-list entries stamped 2+ epochs behind the oldest pinned reader                                                       | a pin never released holds every later free (the ring claim failing freezes the floor: sticky, counted)                                                                                                                                                                                                                                                    | retire_counters: list-n, swept, ring-slots                                                                                            |
| S6 | hold ledger                                    | `retire.vs` `retire_hold_begin/end/abort` (:3892–3944), `rt_lg_*`; consulted by the sweep and the unit scan's emit                                                                                                                                                         | parks a retired block another atom's version still holds; re-queues it when the last hold is released                              | DEGRADED (the ledger could not record a hold): every free under it is refused                                                                                                                                                                                                                                                                              | `rt-kstat-ledger` (used, DEGRADED, holds, releases, …)                                                                                |
| S7 | unit-end scan                                  | `retire.vs` `unit_push` / `unit_close` / `rt_unit_scan` / `rt_unit_claim` / `rt_unit_bottom_relieve`; birth journal (131,070 entries of [offset][tid]: a claimed entry keeps its offset, tid := CLAIMED), roots journal (262,140, circular under the open-frame watermark) | a unit's births that no root reaches — every non-atom temporary of a task, a request, a form that runs no task                     | the unit never ends (a loop inside one form that opens no unit); journal overflow in the frame's window; the scan budget; frame nesting past 32 — each closes inconclusive and releases nothing. A pop that empties the stack RELIEVES the bottom (the form still runs: its locals are roots no journal shows) — past half a ring its births are forgotten | `rt-kstat-unit-reclaimed`, `-unit-scan-visits`, journal headers [tail live ovf] (regions at cells 724 / 728), kernel `unit_forgotten` |
| S8 | owned-blob rule + write windows + birth stamps | `retire.vs` `rt_owned_blob` (:871), `retire_blob_fresh` (:2472); `alloc.vs` class-15 birth stamps                                                                                                                                                                          | a big string (class-15 STRING_LEAF) the atom's version owned; a statement swap's write window proves no other holder               | a blob handed out before the window: kept (a leak of that blob)                                                                                                                                                                                                                                                                                            | `retire_diff_stats` emitted / candidates released                                                                                     |
| S9 | bounded everything                             | retired list 131,070 (:519), frontier 262,144 (:511), journals 131,070 / 262,140 (:364–365), unit frames 32 (:367), reader ring 262,144 (:379)                                                                                                                             | — (the bound itself)                                                                                                               | a full structure refuses the entry: the block leaks, counted                                                                                                                                                                                                                                                                                               | retire_counters `overflow` (#5), journal ovf words, DQ dropped                                                                        |

## 2. Which strategy owns a temporary

Walk this before measuring:

1. **Is it an atom's version** (anything `swap!` / `reset!` / `compare-and-set!` / `send` / `alter` / `vswap!`
   replaces)? → S1 at the write, guarded by S2/S3/S4, freed by S5, arbitrated by S6. Check the write path calls
   `rt-atom-retire!` with the replaced version (§4.1).
2. **Is it born inside a unit and reached by no root** (a form's, a task's, a request's working values)? → S7 at the
   unit's end. Check a unit actually ends around it (§4.2).
3. **Is it a big string** an atom's version owns? → S8 inside S1.
4. **Is it a cache, intern table or registry** (keywords, symbols, vars, the box caches, multimethod tables)? → none
   of the above reclaims it: such a structure is a ROOT. Check it is bounded (direct-mapped, a fixed domain) or that
   its growth is the program's own request (§4.3).
5. **None of the above** → it has no reclaim strategy. That is a finding by itself; measure it.

## 3. Soak patterns

The instrument is `vs/bench/reclaim-soak/` (`soak_lib.vs` + `run`): a shape program repeats one workload for R
rounds, each round a task unit (`vs.core/rt-unit-begin` / `rt-unit-end` — a request's shape), and prints a `SOAK`
line every E rounds with the slab's live state:

- live blocks per class 0–14 (`js/kr.alloc_class_audit`, the allocator's bitmap census — exact, not sampled) and
  bytes by class block size, plus class 15's ALLOCATED and RETIRED bytes (`rt-kstat-c15`);
- retire_counters (`rt-kstat-epoch`): list-n, retired, swept, **overflow**, refused;
- unit counters: units, reclaimed, scan visits;
- the deferred queue's header cells 740..756 and both journal headers, read raw through `rt-kstat-slot`.

`run` takes the slope from the SECOND line (the first batch warms the box caches and the intern tables) to the last
and prints `verdict FLAT` under 64 B a round, `GROWS` otherwise, with the per-class breakdown and every counter's
delta. A GROWS verdict names its first suspect by which number moved:

| moved                                                                          | suspect                                                                                             |
| ------------------------------------------------------------------------------ | --------------------------------------------------------------------------------------------------- |
| classes 7–14 (map / vector / set roots and nodes), reclaimed flat              | a write path that does not retire (S1 omission) or retires nothing (S2 skip, S3 inconclusive)       |
| classes 3–6 (boxes, small strings, closures, staging) with reclaimed advancing | a holding site keeping temporaries alive (a cache, a registry, a value parked in an atom by design) |
| everything, reclaimed flat                                                     | no unit ends around the workload (S7 never runs), or the journals overflowed (`jb`/`jr` ovf moving) |
| `ovf` / DQ dropped / journal ovf                                               | an S9 bound fired: each firing is a permanent leak                                                  |
| DQ len rising                                                                  | the repay queue falls behind (S4 is itself the leak)                                                |

**Instruments must be faithful.** A kernel change is measured on the gen-0 of a cut over it (`chain <dir> cut`: the
frozen pair's compiler over the new kernel). A corpus change is measured on a builder whose compiler is the NEW corpus
compiled by itself: at base `06a0d1608b` gen-1 is not that (numeric core fns as values throw NPE on every gen-1, the
base's included — ML-14), so it takes gen-2. Smoke every builder with core fns as values before trusting a soak on it
(`(println (reduce + [1 2 3]) (map inc [1 2]) ((comp inc inc) 1))` → `6 (2 3) 3`).

Run each shape TWICE where a fix is concerned — on a builder cut from the base and on one cut from the fix, at the
same round counts — and report both lines. A builder over a kernel or core.vs change: `vs/toolchain/chain <dir> cut
gen1` with the kernel in place (`<dir>/gen1.wasm`, about ten minutes on four cores), then `run -b <dir>/gen1.wasm`.

## 4. The audit procedure for a new mechanic

A new mechanic that creates memory at runtime (a collection kind, a cell type, a cache, a host channel, a new write
path) is audited by these checks, in order. Each has a static half (read the source) and a measured half (a soak).

### 4.1 Every write that replaces a published value retires it

- Static: grep the mechanic for `rt-atom-write!` / `kwrite` / `runtime_cas_BANG`. Each must be followed (on the win)
  by `rt-atom-retire!` with the version it replaced — `prog-h-state-aset-body` (core.vs) is the reference order:
  validate → write → **retire under the mark the write found** → mark the value the caller holds → notify.
- If the old version was handed to code the protocol does not know before the write (an action fn, a validator),
  follow `prog-h-state-swap-loop!`: mark old before the fn sees it; at the win mark the winner FIRST, then retire old.
- Measured: a soak of the write in a loop, paired with the same writes through `swap!` (the twin); the two slopes
  must agree.

### 4.2 Every hand-out is marked (or pinned), and nothing is marked that need not be

- Static: list every channel that gives a slab value to code outside the swap protocol (deref, a watch, a validator,
  an agent action, a host frame, a mailbox). Each must set the escape mark on the version it hands out (S2) — a
  missed mark is a use-after-free, not a leak.
- Measured: the hand-out held across 1,000+ later writes and read back whole (vs/test/vs/swap_escape_test.vs is the
  pattern; bench/reclaim-soak/c_uaf_local.vs is the loop-local form).
- And the inverse: a mark makes the next write retire nothing (S2's skip). A channel that marks on every call turns
  every following write into a leak — measure the "read, then write" shape (a_map_deref).

### 4.3 Every temporary is born inside a unit that ends

- Static: find the loop that drives the mechanic (a server, an event loop, a REPL, a worker). Each iteration that
  does unbounded work must run inside `rt-unit-begin` / `rt-unit-end` (vs.http.server/serve and core.vs task-run!
  are the references). A top-level form is a unit too, but a loop inside one form is ONE unit however long it runs.
- Measured: the shape with and without the unit bracket (soak vs soak-nounit); the bracketed one must be FLAT.

### 4.4 Every table is bounded or owned by the program — and is a root the unit scan can see

- Static: every intern table, cache and registry the mechanic writes. Direct-mapped / fixed-capacity (the `$bdm`
  box memo: 65,536 entries) is bounded by construction; a table keyed by data a program reads at runtime (keywords from
  input, vars by computed name) grows with the data — a ROOT nothing reclaims.
- **Static, the use-after-free half (the 2026-10-20 lesson).** The unit scan (S7) releases every block born in a unit
  that no root it READS reaches. A table that holds its entries as raw words — a flat block of pointers, a HAMT whose
  values are 4-byte offsets (`rt_scan_kv` follows only 256-byte ExtCID values), a raw region-0 cell the keeper sweep
  marks outright without reading through — is NOT such a root: an entry minted inside a unit is released at its close
  while the table goes on answering it. Every such table takes one of two treatments, chosen by its contract:
  - **permanent entries** (an intern table, a registry: entries live as long as the slab): mint the entry and the
    table's own path copy under the unit journal hold (`kernel/unit_journal_hold 1` … `-1`, retire.vs) — never a unit
    birth. string.vs `string_intern` is the reference;
  - **evictable entries** (a direct-mapped memo: `$bdm`, the double cache): the slot is WEAK — `rt_unit_scan` clears
    the slot that names a block it releases (a CAS from the block to 0) before emitting it, and the table re-mints on
    the next miss. The box-cache arm in `rt_unit_scan` is the reference.
    A table BLOCK allocated lazily inside a unit is marked outright by the keeper sweep (cell 65532's anchors) or
    allocated under the journal hold.
- Measured: the fresh-key shape against the bounded-key shape (d_keyword_fresh vs d_keyword_reuse); and a kernel-direct
  rig that mints the entry inside a unit, closes it, advances the epoch three times, sweeps, churns allocations of the
  entry's class, and reads the entry back through the table (`kernel_direct_boxcache_unit.py`,
  `kernel_direct_intern_unit.py`).

### 4.4b A block freed by hand is not the scan's

- A manual-lifetime block (a scratch or staging buffer) allocated through the journaled funnels and freed by its owner
  stays in the birth journal; the scan must not queue it (its slot may belong to someone else by the sweep). The emit
  gate skips a bitmap block whose bit is clear; the kernel's own manual allocations hold the journal instead.

### 4.4c A frame's candidate is a block whose every life in the span is the frame's own

- A slot outlives its journal entry. Freed by hand or by a sweep and handed out again, a block appears in the birth
  journal once per life, and a frame whose span holds an EARLIER life would read the slot's current occupant as its
  own birth — while bounded marking cannot reach that occupant through the blocks of whoever made it (they are no
  candidates of this frame). Measured twice on 2026-10-20: an outer frame released two values under a live map
  (`kernel_direct_unit_mapwrites.py`), and a task's scan queued its own sink and two kernel blocks in use (a fault).
- The rule the kernel now keeps: every allocation records its life — a birth as the frame's own entry, a
  manual-lifetime or directory block as an entry born CLAIMED (`rt_unit_birth` under the journal hold, `rt_unit_life`);
  a claim keeps the offset; any OTHER entry in the span, or appended after the scan's snapshot, that names a candidate
  keeps it (`rt_unit_claim`, `rt_unit_mark_span`). A new allocator path must journal its blocks or record their lives —
  an allocation that leaves no entry reopens this hole (an instance with no unit state is the known residual).
- Measured: a kernel-direct rig that frees a block by hand inside an open frame, lets another path take the slot, and
  closes the frame (`kernel_direct_unit_mapwrites.py` is the shape).

### 4.4d A unit's end releases only what the unit owns

- A task's frame is the task's; the BOTTOM frame belongs to the form that runs the tasks, and that form's locals are
  live roots no journal carries. Never scan the bottom at a task's end (retire.vs `unit_close`: a pop that empties the
  stack relieves it); only the form's own end scans it. The same holds for any value a unit returns past its end: what
  a unit hands back to its caller must be published into an atom (a root) first, or it is released at the close —
  `task-run!` discards its task's answer for this reason.
- Measured: `p_form_local_task.vs` (language level) and `kernel_direct_unit_formlocal.py` (kernel-direct): a value the
  form made, held across task units and atom writes, reads back whole.

### 4.4e Every kind a value can hold has a walker arm

- `rt_scan_value_go` gives up (HARD) on a block it cannot read, and a give-up makes the whole scan inconclusive: the
  settle of every write that meets the kind releases nothing, and so does every unit whose roots reach it. A new value
  kind (a deftype-like block, a new collection, a host handle stored in a map) ships with its arm in the scan walkers
  (`rt_scan_value_go`, which the deferred descent shares) — the sstruct arm (`rt_scan_sstruct`) is the reference:
  identify by the CID word and tag, read the shape, scan the reference fields. The hold-ledger walkers (`rt_lg_value`)
  are a SEPARATE set and must be checked too: today they count no sstruct block (no free depends on it — a value block
  is never an S1 candidate — but a kind S1 can nominate needs its ledger arm before it ships).
- Measured: an atom of the kind written in a loop (`a_kind_deftype`, `a_kind_record`) — FLAT, with reclaimed tracking
  the writes.

### 4.4f A holder that dies releases what it held

- The hold ledger counts holds per holder (an atom, a var, a side table). When the unit scan releases a dead holder
  (an atom made per request), nothing releases the holds it took, and its last value stays held for good (ML-12,
  filed for a ruling). Until that ruling: a mechanic that makes holders per request (an atom per request, a volatile
  per call) is a leak site — measure it with `d_atom_fresh`'s shape and prefer one long-lived holder.

### 4.5 Every bound counts its overflow

- Static: a capped structure's refusal path must increment a counter readable from a soak (S9's list).
- Measured: the counters' deltas over a long soak are 0 for every non-adversarial shape.

# EM4 C8 — the contention-domain doors on VS, proposed

_EM4's C8, suite-first half, 2026-10-19 ET. A **proposal only**: no
line of VS's atom implementation changes in this dispatch, and the plan decides none of it. Readings are PRE-BRANCH-A
(main `620e4c4f06`'s builder; eve at this branch's tree). The frame is `vs/docs/contention-domains.md`; the operator
directions it records (2026-10-18: the atom-boundary rule; contention domains) are applied, not re-argued._

_Steer, 2026-10-19 ET: the eve at this branch's tree is the working lineage's fork, not canonical eve (VSv1 is
`e3acd6dad`), so every eve-side statement below — eve's store door, its tag space, FORMAT-DECISIONS' numbering — is
fork-relative, and the tag named below is a placeholder in the fork's tag space, not a format decision. VS's side (the
boundary gate, the doors' shape, the pointer-value's fields) is unchanged by it._

## 0. What stands today, measured

| reading                                                                                                                                                                                                     | result                                                                                                                                                                                                                                                                                                                                                                                                                                           | where                   |
| ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ----------------------- |
| the boundary gate on VS's kernel atoms — a nested value from atom A stored into B through `swap!`, `reset!`, `compare-and-set!`, a watch, a transient over A's value, a def-held atom; A churned 200 writes | **PASS**, all six (`VS-TEST: files=1 pass=1`) — the hold ledger (`retire.vs`) keeps B whole today                                                                                                                                                                                                                                                                                                                                                | `boundary_gate_test.vs` |
| eve's root store door (eve's `src/eve/atom.cljc:435` `resolve-new-ptr`)                                                                                                                                     | an eve root of the **same slab domain** is stored as its header offset — shared, even when it is another atom's tree (spike S7's shape: two atoms of one heap domain); one of a **different** domain is **refused**: `swap!: Eve value was allocated in a different slab domain; construct it with the atom's domain sio` (the differential suite met it: `differential/replay.sh jvm`, atom rows, before the driver handed eve atoms host data) | read; ran               |
| eve's nested store                                                                                                                                                                                          | a nested eve value inside a stored host collection becomes a pointer at the codec's `IEveRoot` branch (ARCHITECTURE.md §4.0 cites `codec.clj:561-600`) — the same "same domain ⇒ share" rule                                                                                                                                                                                                                                                     | read                    |
| eve's deref door                                                                                                                                                                                            | plain `deref` materializes (`mmap-deref` → `d/eve->clj`); `$` (`atom.cljc:723`) runs `f` over the lazy value under the pinned epoch, "f's result must not keep the value"                                                                                                                                                                                                                                                                        | read                    |
| eve's atoms on the JVM answer no `swap-vals!` / `reset-vals!`                                                                                                                                               | `ClassCastException: eve.atom.MmapAtom cannot be cast to clojure.lang.IAtom2` (the differential suite's `:atom` seeds 1, 2) — `atom.cljc`'s, EM2's file: reported, not changed here                                                                                                                                                                                                                                                              | ran                     |

So the wall is closed on VS today by a counter (the ledger) and on eve by a refusal that tests the **slab domain**, not
the **atom**: two atoms of one domain share freely. Neither is the door the direction names.

## 1. The store door — `swap!`, `reset!`, `compare-and-set!`, transients, watches, the runtime's atoms

**Rule** (contention-domains §4): what an atom holds after a store is wholly its own; anything interior to another
domain is copied into the storing atom's pages first.

**Proposal: an atom is a page owner, and the door is eve's existing domain check made per atom, with its throw
replaced by a copy.**

- **Ownership without counting.** Every page an atom's writer allocates into carries the owning atom's domain id in
  its page header (the page tier already has per-page headers; thread-owned pages, D2's clause, is the same idea at the
  storage tier). "Is this node mine?" is the page lookup of the node's offset — O(1), no registration, no count, no
  scan of who holds what.
- **The walk.** `materialize-into(a, v)`: from v's root, a node whose page is a's is a's own and is not entered (a
  path copy of a's previous version is a's own at every untouched node, so a same-atom swap visits only the new path —
  **0 extra cost**, R-9's bar); a node of any other owner is copied into a's pages, its children visited the same way;
  a host value (not yet in any atom: a computation's temporary in the runtime domain) is written as it is today.
- **Where, in VS's current implementation** (`vs/src/vs/core.vs`, THE CAS-RETRY DRIVERS): the candidate after `f` and
  the validator and before the CAS (`prog-h-state-pinned-apply`'s answer), `reset!`'s value, `compare-and-set!`'s new
  value — one call, `materialize-into`, at each, inside the writer's pin; a lost CAS frees the copy with the rest of its
  tree (model 5). **In eve** (every host): `resolve-new-ptr`'s `(not (identical? (alloc/sio-root vs) …))` becomes the
  per-atom owner test and its `throw` becomes the copy; the codec's `IEveRoot` branch the same.
- **Transients.** A transient over A's value, persisted and stored into B: its first-touch source nodes are A's (rule 1
  of ARCHITECTURE §5.1: never freed by the transient); B's store copies them like any foreign node. Nothing new.
- **Watches** deliver `old` and `new` to the watch fn under the writer's pin; a watch fn that stores either into an
  atom goes through that atom's store door. "Materialized" (contention-domains §7) then holds by the door, with no copy
  for a watch that only reads.
- **The runtime's own atoms** (def-held atoms, the var registry): the runtime domain. Same door; its internals may be
  lax only where no observable behavior depends on it (the laxity invariant, CORRECTNESS §5).
- **Pre-flip, VS's kernel atoms:** all atoms share one slab and no page names an owner, so "foreign" is not decidable
  from a block; the ledger stands in until the flip deletes it (EM9). This proposal changes nothing before then.

## 2. The deref door

**Rule** (§5): plain `deref` materializes recursively into the derefer's domain, bottoming out in the runtime domain;
`$` is the bounded, pinned region where lazy navigation is permitted, and what exits it materializes.

- **Plain `deref`:** `materialize-into(runtime-domain, root)`, by the same walk with the runtime domain as the owner.
  Its cost is R-10: linear in the value, where the kernel's deref is a flat ~550 ns (PERFORMANCE.md).
- **`$`:** `(eve.atom/$ a f & args)` as eve has it — `f` runs over the pinned version's nodes; its result is walked
  with `materialize-into(runtime-domain, …)` as the pin is released, so a result that kept an interior node gets a copy
  (today eve's `$` documents "f's result must not keep the value" and does not enforce it — that is S7's origin).
- **The lever, named, not taken** (ARCHITECTURE §5.2: the runtime domain's laxity is cost-only): a deref whose result
  never leaves its form could hand out the pinned nodes and copy only what escapes the form. That is the nursery shape
  ARCHITECTURE §5.1 set aside — sound only if every publish point copies (a store, a `def`, a cross-thread send, an
  escaping return, a closure, a lazy seq). **Recommendation: take plain materialization; read R-10 on landing B; reach
  for the lever only if R-10 misses its row, with its publish points as its test list.**

## 3. The 4D pointer-value

contention-domains §2: (domain, atom, version, path); designates, never grants; resolves at its deref or fails
cleanly. Two forms: the **atom reference** (version unpinned) and the **lens** (version-pinned).

| component | proposed encoding                                                                                       | why                                                                                                                                                       |
| --------- | ------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------- |
| domain    | `[peer:u32 local:u32]` — the peer (a process, a broker participant) and the page-owner domain within it | the brief left "peer id, domain id or both" as a naming detail; both, so a pointer-value is meaningful across peers and the local half is §1's page owner |
| atom      | `u32`, the atom's slot in its domain (eve.atom's registry slot)                                         | what `eve.atom` already names an atom by                                                                                                                  |
| version   | `u64` epoch at the pin, or **nil** for an atom reference                                                | the epoch is what the retire queue keys by (`{offsets, epoch}`)                                                                                           |
| path      | a vector of keys (the lens's `get-in` path) — **never slab offsets**                                    | classical pointers never travel (§3); a path re-resolves against the version's root                                                                       |

**In eve's bytes** (when a pointer-value is stored inside an eve collection or sent to a peer): a value tag of its
own — in the fork's tag space **0x20**, a placeholder (no tag decided, steer 2026-10-19) — the first free value tag (0x01–0x1C are assigned, 0x1D–0x1F are block type ids, FORMAT-DECISIONS
§7, §9, §10): `[0xEE 0xDB 0x20][peer:u32LE][local:u32LE][atom:u32LE][version:u64LE, 0xFF… for none][path: its EVE
bytes]`. It holds no slab offset, so a shared-domain write may carry it (unlike REF 0x15).

**Resolution** (`deref` of a pointer-value): domain unknown, or no such atom → `ex-info` `{:vs.domain/failure
:unresolvable}`. An atom reference → `(get-in @atom path)`, materialized as any deref. A lens → its version's root only
while that version is the atom's current one, or while the deref's own form holds that version's epoch pinned (its
first touch of the atom); otherwise `{:vs.domain/failure :version-retired}`. Nothing is retained for a lens and nothing
counts lenses: a version lives exactly as long as the model says (superseded, then freed below the minimum pinned
epoch), and a lens reports the miss — the walled world's failure (contention-domains §9), never a wrong read.

**Test:** `pointer_value_test.vs` — written against the proposed `vs.domain` (`ref`, `lens`, `lens*`, `coords`), which
does not exist: it walls by design until the proposal is taken.

## 4. Cost (R-9, R-10)

`c8_cost.clj`, eve's own atoms on the JVM (in-process heap domain; medians of 5 rounds). The figures are §5 of the
the (EM4-REPORT.md), where they are tabled with VS's kernel's.

## 5. What this proposal asks of whom

| piece                                                                                                                                 | owner                                               | precondition                     |
| ------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------- | -------------------------------- |
| the page-owner id in page headers; `materialize-into`; `resolve-new-ptr` and the codec's `IEveRoot` branch per atom, the throw a copy | EM2 (eve's store path, every host)                  | —                                |
| VS's store door at the CAS drivers; plain deref and `$`'s exit through the walk                                                       | EM4's held half / EM9                               | the flip (VS's values are eve's) |
| `vs.domain` (ref, lens, resolution) and tag 0x20 in FORMAT-DECISIONS                                                                  | EM4's held half; FORMAT-DECISIONS on every eve host | §1's page owner                  |

## 6. The held half (2026-10-20 ET): re-read on the post-Branch-A analyzer, the pointer contract run, the costs on VS

_Still a proposal: no line of VS's atom implementation changes. Base: `claude/EM4-eve-types-vs` after unit 0 (main
`281b20e73` merged: the post-Branch-A analyzer and the declare fix; committed builder `4fdc2474`)._

- **The boundary gate** (`boundary_gate_test.vs`, unchanged) on the post-Branch-A builder: **7 passed, 0 failed**
  [ran] — swap!, reset!, compare-and-set!, a watch, a transient over A's value and a def-held atom; A reset and churned
  200 writes, its pages reused (VS's kernel atoms share one slab, so a churned A's freed blocks are what B's would be
  read through if B held A's interior). The ledger keeps B whole pre-flip; after the flip the door must (§1).
- **The pointer-value's contract, run** (`pointer_model_test.vs`, new): the contract of `pointer_value_test.vs` against
  a model of the proposed `vs.domain` over VS's current atoms — coordinates `{:domain [peer local] :atom :version
  :path}` as plain data; a reference follows its atom; a lens answers its own version's subtree or
  `{:vs.domain/failure :version-retired}`, including a lens stored inside another atom and read after 100 writes to its
  atom; an unknown domain or atom `{:vs.domain/failure :unresolvable}`. **12 passed, 0 failed** on the committed builder
  [ran]. The model pairs each version with its own root in one side cell a watch replaces, which is what makes a stale
  lens fail rather than read the current root; the proposal's version is the retire queue's epoch and keeps no side
  cell (§3). `pointer_value_test.vs` stays the contract against `vs.domain` itself (listed in `.vs-test-fixtures`: it
  walls until that namespace exists).
- **Identity is what both doors key on**, and VS lost it through every list until this half (`../identity/`): a value
  read back out of a list, a rest arg, `cons` or `apply` over a list was a copy of the value's block. For the doors that
  would have been fatal — a page-owner test of a copy answers "not mine", and an atom passed as a rest arg could not be
  swapped at all (`unaligned atomic`). Fixed in this half (program_runtime.vs `$inline_val_p`; EM4 held-half report §2).
- **Costs on VS** (`c8_cost.vs`, new: the door's walk modeled at its worst — every collection node rebuilt — against
  the kernel's deref and `$`-style navigation): readings in the held-half report §6 — the kernel's deref flat (3.5 µs
  at 3 and at 500 entries), a navigation flat (47 µs), the walk through transients ~150 µs and ~27 KB a rebuilt
  collection (216 ms and 44.4 MB at 500 entries). So the door copies nodes; it is not a rebuild through transients.

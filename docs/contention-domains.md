# Contention Domains: The Frame

Read this alongside [`memory-model.md`](memory-model.md). That page gives
the reclamation model — the tally, the epochs, the protocol, and VSv1's
walk it came from — as the thing to implement. This page gives the _frame of mind_ the model lives inside:
what an atom's boundary is, what may cross it, and how to recognize a
design that has quietly left the frame. Most expensive mistakes in this
codebase have not been mechanism bugs; they have been designs that
assumed a different frame and then needed machinery this system refuses
to have.

This is a frame, not a mechanism. Where the boundaries are enforced in
code is other documents' subject (the tally in
[`memory-model.md`](memory-model.md); the enforcement points for the eve
migration belong to its EM2/EM4 units, not to this page).

## The frame in five lines

- **An atom is a contention domain.** Its boundary is crossed only by deref
  (`@`) and swap — both transactional, both written in the program text.
- **What travels between atoms is values and pointer-values.** A
  pointer-value designates; it never grants access. It takes effect only
  through a deref, at the point of use.
- **Classical pointers never travel.** A slab reference into a tree is
  implementation inside one atom's pages, and it stays there.
- **Storing a foreign value into an atom copies it in.** There are no
  foreign references inside an atom — its tree is wholly its own.
- **If a design needs to count, register, or scan who holds a reference,
  the wall has already gone porous.** Close the door instead of policing
  what slipped through it.

## 1. The wall

An atom is a contention domain: one owner discipline, one writer-side
story, one tree that is wholly its own. Threads, processes, and peers do
not reach into an atom; they transact with it.

There are exactly two doors, and you can see both in the source text:

- **deref** (`@a`) — a transactional read. A form reads each atom as of
  its first touch of that atom (snapshots are per-atom, never a
  cross-atom global instant), and its own writes are visible to it.
- **swap** — a transactional write. The new value is computed from the
  old, installed by CAS; a lost CAS frees its own tree.

Everything else in this document is a consequence of keeping those two
doors the _only_ doors. The boundary is the load-bearing idea — not any
naming scheme, not any particular representation.

## 2. What travels: pointer-values

The word "pointer" means something specific here, and it is not the
classical object. A **pointer-value** is first-class data that designates
a place inside an atom:

- It **designates but does not grant access**. Holding one gives you
  nothing by itself. It takes effect only when you deref it, at the
  point of use, in your own transaction.
- It is **inert while stored**. It can sit in another atom, in a var, in
  a registry, indefinitely, without obligating the system to anything.
- It **fails loudly or not at all**. Resolution either produces the
  value or fails cleanly, there and then, in front of the code that
  asked. It can never silently read wrong data.

Read as coordinates, a pointer-value is a 4D address into an atom:
**(domain, atom, version, path)** — which domain's atom, which atom,
which version of it, and which path within that version's tree. The
coordinates are the whole story: there is no hidden fifth component, no
ambient capability.

Two everyday forms:

- **Atom reference** — unpinned. It names the atom; deref resolves it
  to the atom's _current_ value. Storing one is understood by everyone
  to be a moving target: you get whatever the atom holds when you look.
- **Lens** — version-pinned. It names one fixed subtree of one fixed
  version. At that version the path denotes that subtree forever; the
  only failure available to it is "that version is no longer retained,"
  which reports itself at deref time.

Choosing between storing a lens and storing a materialized value is
the programmer's retention decision, made at store time with eyes open:
the lens saves the copy and accepts that resolution can later fail; the
value pays the copy and is owned outright.

## 3. What never travels: classical pointers

Inside one atom, the implementation is as pointer-rich as it likes —
slab references between a tree's nodes are how the tree exists. Those
are **classical pointers**, and they are atom-internal objects. They are
never stored in another atom and never cross a domain boundary.

The reason is the wall itself: the moment an interior pointer of atom A
is held by atom B, two contention domains share mutable structure, and
neither domain's writer can reason about its own tree — A's next swap
cannot know what B is looking at. Every soundness property in the
reclamation model (the writer-side diff, epoch-gated freeing) rests on
this never happening.

## 4. The boundary rule

Storing into an atom **materializes** any foreign subtrees into the
storing atom's own pages (`$` semantics). What an atom holds after a
store is, through and through, its own.

- The cost falls only on genuine cross-domain transfers. A swap whose
  new value is built from the atom's own current value contains nothing
  foreign and pays nothing.
- In-flight holdings need no protection machinery of their own. A form
  that deref'd an atom holds its reading under the **epoch pin**: it
  reads the atom as of its first touch, and the epoch discipline keeps
  that version's pages stable for the duration. Nothing is registered,
  counted, or marked per block held. The pin, not a ledger, is what a
  hand-out rests on.

## 5. Deref and `$`

Plain deref **materializes recursively**: the value crosses into the
derefer's transaction domain as that domain's own data. Nested derefs
inside the transaction materialize into the same domain, and because a
transaction's own data lives in the runtime domain, materialization
bottoms out there. A result that is then stored into another atom
crosses another boundary and pays its own materialization there.

`$` is the deliberate counterpart: a **bounded, pinned evaluation
region** in which lazy navigation is permitted — you walk views of the
value under the pin, and what exits the region materializes. Plain deref
performs the crossing implicitly and completely; `$` is how a program
says "navigate first, carry out only what I name." (This is the
operator's Eve rule, Sep 25 2026, carried to VS: slab-backed values must
not escape and outlive epoch protection, so escape is materialization.)

## 6. The runtime domain (VS only)

One domain is special: the **runtime domain**, whose atom holds the
runtime itself — compiler and analyzer state, and each form's
environment, bindings, and temporaries. There is no unowned data in the
model; all of that lives there.

Its _internals_ may be lax: heap-like mechanics for form working data
are permitted inside it. The reason is asymmetry between the two hosts
of this design. Eve-the-library runs on a host (the JVM) that provides a
managed heap and a collector; materialization there targets the heap and
the host cleans up. VS is its own host — there is no heap underneath —
so the runtime domain is where heap-like economics must live if they
live anywhere.

Two constraints, both absolute:

- **Laxity is cost-only.** No observable program behavior — no value,
  no equality, no error — may depend on whether the runtime domain
  used its heap-like internals or strict slab discipline. The moment
  behavior depends on it, heap semantics have leaked into user space
  and there are two languages.
- **The runtime atom is never network-backed.** Peers cannot share a
  heap. Distribution lives entirely in user atoms and pointer-values;
  the runtime domain is a local affair by construction.

What crosses the runtime domain's boundary follows the same rules as
every other boundary: in by deref, out by materialization.

## 7. Sharing across domains: exactly three forms

- **By value.** Materialize at the store; the receiving atom owns its
  copy outright.
- **By pointer-value.** Atom references and lenses travel freely as
  data, inert until deref'd. This is how a registry atom can name a
  hundred data atoms without holding a single foreign subtree.
- **By co-location.** Genuinely shared _mutable_ state lives in **one**
  atom, and everyone transacts with that atom. Data that must change
  together lives together; changes are arbitrated by swap. Watches are
  the reactive form: a watch receives old and new values, materialized
  into the watcher's own domain — a watch is not a state container.

There is no fourth form. A live reference into another domain's pages
is not a sharing mechanism this system has.

## 8. The diagnostic

When a design starts to feel like it needs to **count** holders of a
value, **register** hand-outs, or **scan** for who might still be
holding something before it can free safely — stop. That urge is the
tell that a contention wall has gone porous somewhere upstream:
something let an interior reference cross a boundary, and the design is
now trying to police references one by one because it can no longer
police the boundary once.

Close the door instead. Recent history, read as instances of this one
principle:

- **No counters (D2, Oct 18 2026).** Counts on headers cannot be
  updated across a network — threads and peers write only their own
  pages, and retires queue to the page's owner. That is the
  contention-domain principle at the storage tier;
  the atom is the same principle at the language tier. Both hold
  counters in the old kernel design — the hold ledger and the
  binding-site region holds — are deleted with nothing count-based
  replacing them.
- **Amended inside the runtime domain (Oct 20 2026).** The operator's one-domain ruling (the whole runtime is ONE
  atom domain; every vanilla atom belongs to it; its atoms share references with no `$`) and the §4.1 ruling of
  `reclaim/atom-domains.md` ("you have to tally it") replace, INSIDE the runtime domain only, three entries of this
  section: the no-counters entry above (the tally — writer-maintained holder counts with deferred release,
  `memory-model.md` §THE TALLY — is the one sanctioned count there; the hold ledger and the binding-site holds stay
  deleted), the S7 entry below, and "the walk is sound because the wall holds" (inside the runtime domain there is no
  wall between atoms; the counts are what keep a shared or moved value alive). The licence is the Oct 20 rulings' own
  words, not §6: §6 permits heap-like mechanics "for form working data" only. Across every other domain wall each
  entry stands as written: a count never lives on a remotely-owned page, a foreign value is refused at `swap!`, and a
  crossing copies. (Naming note: the "S7" of the entry below is the Oct 18 defect — a nested value shared by two atoms,
  freed by the first atom's write — not `reclaim/PROCEDURES.md`'s strategy S7, the unit-end journal reclaim.)
- **S7 reframed (Oct 18 2026).** A nested value shared by two atoms,
  freed by the first atom's write, was filed as a defect in the
  retirement diff. It is not an Eve defect: in Eve the scenario cannot
  be constructed, because `$` materializes at atom boundaries. S7 was
  an artifact of VS dropping the boundary rule — §4 above is the fix,
  and it closes S7 by construction rather than by mechanism.
- **The retirement design that follows.** What remains is Eve's:
  the writer diffs old against new at the swap, collects the dead
  blocks while both trees are live, and queues the freeing on the
  epoch retire queue (the model and the walk:
  [`memory-model.md`](memory-model.md)). No hold ledger, no settle
  scan, no per-write reachability question. The walk is sound
  _because_ the wall holds: a diff within one domain can see
  everything that domain's value can reach.

## 9. Two failure taxonomies

|                                         | Porous wall                                                        | Walled                                                               |
| --------------------------------------- | ------------------------------------------------------------------ | -------------------------------------------------------------------- |
| A reference outlives its referent       | reads whatever now occupies the page — plausible garbage, silently | impossible: interiors don't cross                                    |
| A stored pointer-value's target is gone | —                                                                  | the deref fails, loudly, at the use site                             |
| A pinned version is retired early       | —                                                                  | the deref reports the version is no longer retained                  |
| An unpinned reference is followed       | —                                                                  | you get the atom's current value — which is what the reference means |
| Debugging the failure                   | the wrong read happened somewhere, sometime                        | the failure is at the deref that asked, when it asked                |

The walled world's failures are all _misses_: visible, local, and
attributable. The porous world's signature failure is a wrong answer
that looks right. This system chooses misses.

## Operator ruling, 2026-11-21 (ET) — streams that cross no atom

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

In this frame a stream from io or disk to io or disk makes no deref and no swap, so it crosses no domain's boundary and
holds no domain's state; only a stage that stores into an atom copies in, as every foreign value does (§The frame in
five lines).

## Where the details live

- The model to implement — the tally, the protocol, the walk it came from,
  and what the model does not contain: [`memory-model.md`](memory-model.md)
- The current kernel's divergences from that model, as measured:
  [`reclaim/`](reclaim/README.md)
- Network atoms: eve's `doc/network-atoms/`

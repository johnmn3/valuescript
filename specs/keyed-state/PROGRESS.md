# Keyed-state scalar replacement (KSR): progress

Lane: grok/keyed-state-z, cut from claude/zealous-lamport-t99phl. Switch: `VS_KSR`
(off only when exactly "0", read once per process like SBV's `sbv-on?`; served in
`scripts/mesh-fast` GUEST_SWITCHES so `bench/museum/run.sh --sets lanes` toggles it).

## Claims (museum catalog, specs/museum/README.md)

- **c17 — maps / records as loop state.** Catalog: "**gap**: scalar replacement of keyed
  state (fields as slots, SBV generalized from vectors to maps/records)", lane: none.
  Probes: map_loop_state (5-key map in a loop, assoc/update per step), record_reduce
  (defrecord via ->Stats in a reduce), nested_state (update-in / assoc-in on a nested map).
  Baseline, builder a1e26109, base switches (catalog): map_loop_state 94, record_reduce 360,
  nested_state 152 allocations per unit.
- **c10 — small maps as state.** Catalog: "LIN + scalar replacement of maps and records
  (SBV's idea for keyed state)", lane: none. Probes: bank_sim (5-key map, loop,
  assoc/update), record_bodies (defrecord Body, assoc / ->Body, two states per step),
  fsm_scan (5-key map as reduce state, case on a key). Baseline: bank_sim 66,
  record_bodies 231, fsm_scan 75 allocations per unit.

## The analysis

Where a loop/reduce state's key set is statically known at the site — a literal map with
fixed keys, or a defrecord whose fields are fixed by definition — the state is never built
as a map. Each field lives in its own slot; assoc/update on known keys become slot writes;
the map materializes only if the state escapes the site. Conservative fallback to the real
persistent map on anything the analysis cannot see through: unknown-key assoc, merge,
seq/keys/vals over the state, the state passed to an unknown function, dissoc.

This is SBV's proven shape (the `sbv-*` forms in src/vs/analyzer.vs on
grok/static-binding-vecs-z, specs/static-vecs/PROGRESS.md) generalized from vector
positions to named keys. The probes' step functions are named fns in the same namespace
(step, add, round, apply-tx), so the rewrite must cover a namespace-local step fn whose
state parameter is used only through known-key get/assoc/update/threading and returned —
fn and call sites rewritten together, bailing if the fn is ever referenced as a value,
called from outside the site, or the state escapes inside it.

## Order of work

1. Claims (this file).
2. Census on the baseline builder: allocations per unit for the six probes, split into
   the state map itself vs its entries vs its values (the split decides whether the
   analysis pays). Re-derivation first, per the phantom-defect clause: every number at
   the current pin, provenance line on every claim.
3. Design against SBV's analyzer forms; implement on the fast loop only
   (docs/procedure.md §1). No kernel ports, no macro/emitter rules — if the design needs
   one, it stops and goes to stream 1 as a named item.
4. Bar: per category on one builder, VS_KSR on/off (`run.sh --sets lanes --workers "1 4"`):
   c17 and c10 allocation counts fall; no other category's count rises; every probe's
   hash equals refs.tsv. Times reported with load1 as information only.

## Log

- 2026-11-24 ~20:15 ET — lane stood up. Local worktree add failed on the inode quota
  (`fatal: cannot create directory at 'records/vs.jit-wasm/w5-emit-eq-typekey/built': Disk quota exceeded`
  at 65% of 104,935 files); working tree moved to J (~/keyed), the lanes' sanctioned route.
- 2026-11-24 ~20:25 ET — branch grok/keyed-state-z created from integration tip 35d782fe88; claims committed and pushed.

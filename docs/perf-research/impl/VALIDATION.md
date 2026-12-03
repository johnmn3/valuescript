# VALIDATION — the lever batch, built and tested (validation agent)

Branch `claude/determined-galileo-auth95`. Times US Eastern.

## The split (coordinator's list, 2026-12-03 ~11:45 PM ET Dec 2)

| item | owner | state |
|---|---|---|
| 1 merge levers-3 ec6eef789d4 into each lever branch | other agent | this branch already composes all four with it (55a1146462) |
| 2 `scope_per_form_test` red on main | other agent | |
| 3 `multimethod_atom_test` compile rc 1 | other agent | |
| 4 int-key-door, T9 byte read, kw-hash-memo | **validation agent** | pending build |
| 5 P5 seq + list cursor | **validation agent** | FIXED at 8e1b319738 (arity 11/9 > 8; `k` counter shadowed the kind); test pending build |
| 6 P6 fused reduce-map | **validation agent** | pending build |
| 7 P2 protocol call-site cache | **validation agent** | pending build |
| 8 P9 vec-conj under one guard | **validation agent** | pending build |
| 9 T5(3) boxed `=` against a constant | **validation agent** | pending build (parity on the built pair) |
| 10 T8 hoist | **validation agent** | pending build |
| 11 T3/T6 tally | other agent | carried in this branch's build; a red traced to it is handed over, not fixed here |
| 12 P1 record-struct | other agent | carried in this branch's build; same |
| 13 T1 raw loop carry (`VS_T1=1`) | **validation agent** | pending build (parity, tests under VS_T1=1, fixture copy) |

Also fixed here, pre-existing on main 0e7e50b800 (re-derived in a fresh main worktree): the pre-commit hook's
check-retired leg read `$PWD/.vs-retired-surfaces`, a host path `vs run`'s guest cannot see, so every hooked commit
failed — 4dca3fec33.

## The build

One `vs build --land <work> <commit> --kernel` over this branch (change list: every lever above except T7; T7 needs
engine packs for darwin-aarch64 and linux-x86_64 from the 1brc seat).

**Built and committed: 95eb1f6d69** (the pair in `src/vs/kernel/wasm/` of this branch — check it out and `vs test`; items
11 and 12 can be tested on it without a second build). Inputs: 9a199a4a34 (levers-3 ec6eef789d4, lever-emit ac30143189,
lever-t1 a73939d3cf, lever-p1 7612c8c425, lever-tally 7fe4ffa0b3) + 4e7e48095b + the harvest 8175948e3a.

- harvest 1 REFUSED: `E 3 … Unable to resolve symbol: -list5` — P1 (f775a231e1) called macros.vs's -list5 at 2148,
  defined at 2447. FIXED 4e7e48095b (the call is -list5's own body, (-make-list (-acc5 …)); no line moved). **Item 12's
  owner: this fix is on this branch; lever-p1 still has the forward reference.**
- harvest 2: kernel ports program_runtime 3168/3168 and vars 38/38 KERNEL-ENCODE-PARITY equal; corpus 50 records;
  RECORDS-CHECK definitions 18980 · stale 0 · doubled 0
- landing 12:56:01 → 01:27:41 AM ET: kernel K1 64df3f87db38a354 · runtime K1 cba89232d69736b6 · linked 108b46f9caca0f1a ·
  SPEED-GATE 17.62 s vs 351efa220034516f 19.17 s ratio 0.92 PASS · UNRESOLVED-CALLEES CLEAN · core cf7d9f9b6fe5fa1d ·
  dev image c69c354049e86c9d (key 108b46f9caca0f1a-5b51be3b9e7e54b1)

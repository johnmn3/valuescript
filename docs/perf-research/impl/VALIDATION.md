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
engine packs for darwin-aarch64 and linux-x86_64 from the 1brc seat). The pair's path, its records-check line and the
test lines are appended below when it exists, so items 11 and 12 can be tested on it without a second build.

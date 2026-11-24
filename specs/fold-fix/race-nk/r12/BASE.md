# The race lineage on main — the base to rebase onto (2026-11-20)

**Branch `1brc-race-nice-keller` (johnmn3/valuescript), source base `dc6ad5cee3`.**

## What is in it

- main @ `a0b1b4a8dc` (the macro lane's landing a5e9a058: D11, D12 …; eve vendored as records; deftype interface
  dispatch in core) merged with the race lineage: R11 (U4b record folds on the flat path, U1 flat-map arms, the hash
  memo and slot_store fixes, eve-on-VS) + pair 21 (the other race lane's fold edits: nonl scan, take-once, right-size).
- Merge resolution worth knowing: `src/vs/core.vs` — main's `prog-h-iface-method` wrappers (ILookup valAt,
  IPersistentCollection cons, IPersistentStack peek/pop, Reversible rseq, Counted count, `implements?` predicates) sit
  OUTSIDE the race's flat-map / line-view / tuple arms; `prog-h-jdt?` excludes the race's struct blocks (flat map,
  line view, line range, tuple). `program_runtime.vs` count / `map?`, `interop.vs` class-name-of: both sides kept.
  `toolchain/records.py`: the race line fold's 328/332/336 in both layout families.

## What is NOT in it yet (R12, building)

- The records tree, `kernel.wasm` / `runtime.wasm` and the pair at `dc6ad5cee3` are main's, not this source's: the
  installed pair (builder `a5e9a058`) runs main's compiler. Records are mid-regeneration.
- R12 (`specs/fold-fix/race-nk/r12/r12-build.sh`, `r12-eve2.sh`) re-mints them (minter a5e9a058) and lands the pair;
  it lands as commits ON TOP of `dc6ad5cee3` that touch only `records/`, `src/vs/kernel/wasm/*.wasm` and the pair files
  (no `.vs` source). Then the branch is banked to `1brc`.

## How to rebase

- Rebase / merge your source work onto `dc6ad5cee3` now. When R12 lands, take its commits (a fast-forward of this
  branch); your source changes do not conflict with them.
- Records are derived: never hand-merge a `records/` conflict — take one side and re-mint (`vs/docs/procedure.md`).
- Until R12 lands, do not judge race behaviour (flat-map folds, 1BRC timings) on this branch's installed pair; use
  `1brc` @ `b5e21f747` (pair R11) or `8684870531` (pair 21) for that.

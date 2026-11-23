# binary-native spike — STATUS

- Branch: `spike/binary-native`, base: `6b3cda03e7d2bc451b248bdede1f92b09e81dd3b` (origin main, ls-remote-verified 2026-11-23).
- Clone: ~/workspace/binary-native-spike/vs. NOTE: direct SSH clones through the egress proxy failed
  repeatedly (connection closed mid-fetch; two attempts corrupted by racing background clones).
  Final clone built from the local syntax-lane clone's object store (--no-hardlinks), origin reset
  to git@github.com:johnmn3/valuescript.git, HEAD verified == ls-remote main tip, tree clean.
- Operator authorization for processing this clone (incl. execution-risk re-triggers):
  John Newman, 2026-11-23 11:06 AM ET, in chat.

## Log
- 2026-11-23 ~11:2x ET: STEP 0 done (clone rebuilt, branch created). Phase 1 census started.
- 2026-11-23 ~11:5x ET: Phase 1 banked — SPEC.md (census at base pin + 7 decisions, 5 forks named).
  Key facts: strings are flat-bytes leaves (typekey 0x9b9c9d32, len@+16, bytes@+24); BIGDEC/RATIO
  already ride that layout as own typekeys -> binary = new typekey 'byte' 0x62797465 (D1).
  bytes? is taken (byte-array kind 1) -> predicate is binary? (FORK 4). Prices named in SPEC §5.
  Next: Phase 2 kernel investigation (leaf construction path: kernel/string_create, leaf_seal).

# alloc-pattern — Track 3, the allocator comparison set

Per plan §5: a fixed set of allocation-pattern workloads run
against glibc malloc, jemalloc, mimalloc, and the VS slab (via a
VS program performing the same alloc/free pattern). Labelled
honestly, as the plan requires: this compares _workload-level_
memory behaviour, not allocator APIs — the slab is not a malloc.
Lane C's deliverable is the pattern and its correctness; the
memory numbers are the pilot's, on the server.

## The pattern (parameter card, binding on all columns)

- Stream: xorshift32, seed `0x9E3779B9` (the lane's stream).
- Rounds R = 8, blocks per round M = 30000 (argv-overridable in
  both programs).
- Per block j (global index), draws in order: (1) size draw u:
  `c = u mod 100`; c<70 → `16 + ((u>>8) mod 48)` B; 70≤c<95 →
  `128 + ((u>>8) mod 896)` B; c≥95 → `4096 + ((u>>8) mod 61440)`
  B. (2) keep draw k: keep iff `(k mod 16) < 3`.
- Fill: every byte = `v(j) = (j * 2654435761 >> 24) & 0xFF`.
- Lifetime: non-kept blocks freed at once; a round's kept blocks
  are freed at the end of round r+2 (3-round ring); survivors
  freed at exit. Churn ≈ 8× the live set.
- Checksum: FNV-1a/64 folded at each free, in free order, over
  the block's size (8 bytes LE) and the bytes at offsets 0,
  size/2, size−1. Identical in every column by construction.

## Columns and verification

| Column         | Vehicle                                              | State                                                                                                                                           |
| -------------- | ---------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------- |
| glibc          | `c/alloc_pattern.c`, plain malloc/free               | full card: checksum `964c9ebc15ccb473` (reference)                                                                                              |
| jemalloc 5.3.0 | same binary, `LD_PRELOAD=libjemalloc.so.2`           | full card MATCH                                                                                                                                 |
| mimalloc 2.1.2 | same binary, `LD_PRELOAD=libmimalloc.so.2`           | full card MATCH                                                                                                                                 |
| VS slab        | `vs/alloc_pattern.vs`, one byte-array per allocation | verified at 2 rounds × 3000 on **both hosts** (checksum `8fc7c3d96c18ddb2` = C at the same parameters); the full card is the pilot's server run |

jemalloc/mimalloc were installed on this box for these runs
(`apt-get install libjemalloc2 libmimalloc2.0`); on the server
the pilot links/preloads the same way. Checksum equality across
allocators is expected — the pattern's contents do not depend
on the allocator — and is the row's correctness gate; what the
allocators do with the pattern's _memory_ is the measurement.

## Porting note (recorded for the register)

The VS port's first version diverged from the C stream: a
xorshift32 state kept in a 64-bit long must be masked to 32 bits
after **every** shift-xor step (C's uint32 wraps per operation);
masking only the returned value lets high bits leak into later
draws. The sawtooth-churn VS port masks per step and matched
from the start; this port now does the same.

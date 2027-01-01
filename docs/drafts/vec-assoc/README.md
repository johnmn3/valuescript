# A transient vector of longs, kept unboxed: parked, not to land

`02-raw-longs.patch` and `02-append.vs` (new functions, after the kernel module's last one) keep a transient vector that holds only longs in
the form the Java long arrays use. The smaller patch under it, the store by the index the door already has, is in the release.

On a probe pair it halves the store (1,330 → 640 instructions, 190 → 93 ns), and it was stopped for three reasons
([receipt](../raw/probe-pair.txt)):

- it releases the old block into an outer scope: dead blocks climb to 106,009 in a long loop before one sweep frees them, where the pair
  without it stays within 1,120;
- that scope stays open, so later code takes the slow frame exit: a record's field read goes from 148 to 216 instructions;
- nine reads a store of longs past 65,535 cost 10 % more, a box a read.

It needs a release that stays in its own scope, and reads that make no box, before it is tried again.

# Launches at the branch head, 3c8e703afd9 (2026-12-29, ET)

**No first page yet.** usermanager's first launch at this head, with an empty library store, ended by itself after
882,351 ms (exit 134, the front out of memory). It is not a measurement of the head: two parts of the tree it ran in are
older than its sources (below). The JVM's first page: 4,740 and 5,265 ms (`../2026-12-28-stored-libraries/`).

## Why the filled store failed on 2026-12-28

`../2026-12-28-stored-libraries/` ran 3ecb5486b. A launch that has a library from the store loads some of its texts again
for what a compile asks of them. Where a file of the program's own is loaded before that library, the writer took what the
session made of those texts for the program's, refused it (its home is no file of the write), and the front linked the
program whole. usermanager loads such a file (`vs/carried-resources`) first.

| the writer alone, over one saved session (a part of usermanager, `usermanager.controllers.user`) | refused |
| --- | --- |
| 3ecb5486b | 34 |
| this head (846f7f06d13: what stands in a file that is no part of the write is left out) | 0 |

| a program of seven library lines, a file of its own loaded first | |
| --- | --- |
| 3ecb5486b | 436,821 ms, refused, linked whole, right answer (light reads ran beside it) |
| this head | 16,960 ms, nothing refused, right answer |
| this head, a like program, empty store | 16,141 ms |

For a program this small the store saves nothing: the time is the front's own. `test/hosts/library-records` has the shape
now (programs g and h), 13 of 13 at this head. It was not run at 3ecb5486b.

`plan` in the 16,960 ms launch took 7,124 ms. The same work timed by part over the kept plan (`plantime.vs.txt`, three times), first run, ms:
index 2,315 · needs 1,696 · reach 712 · install parts 399 · name tables 307 · names-in 299 · said 209.

## usermanager, empty store

| step | ms |
| --- | --- |
| seat | 231,246 |
| stream chosen, composed, files laid out | 15,379 |
| plan | 70,256 |
| sessions' input written | 2,578 |
| session of 93 files, its records written | 126,349 + 40,274 |
| session of 87 files, its records written: **refused** | 122 + 20,771 |
| what the last files reach | 30,892 |
| the first session, its records written: **refused** | 43,311 + 29,962 |
| plan again, its input written | 146,199 + 178 |
| the front ran out of memory | after 882,065 in all |

- `seat`: VS's own seat builder was compiled in the launch. Its source changed in this branch and the engine pack the tree
  borrows has the older one. A pack of this head would have it; what `seat` then takes is not measured.
- Programs of under 5 s are left out of `head-empty.procs.txt`.
- The refusals: `RECORDS-LOST … string_separator.cljc lfn394aa640`, a private function's name that two sessions made
  differently. c32ff85d3d9 mends it in the kernel's source; the pair in this tree (e355e094286b03a7) is older than that.
  Several sessions need a pair with it.
- The front out of memory, on the way back to one session for 203 files: cause not known.

## Stand-ins

The C compiler from a folder on this machine; the database in memory; HOME and the program's folder in RAM; the front built
by this machine's own C compiler; the engine pack and VS's compiled Java layer of 3ecb5486b under this tree's keys (the
layer's one file that this head's changes reach, `eve.vsrb.deps`, regenerated from this head's code: 5,480,154 bytes, equal;
minting the layer itself ran out of memory, exit 134). The small programs ran with this machine's C compiler (VS_HOST_CC=1).

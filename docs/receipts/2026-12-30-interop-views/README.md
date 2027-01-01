# Records and types in a program that loads vs.interop, 2026-12-30

A program that names a Java class loads `vs.interop`. There every `=`, `hash` and `assoc` of a record or a `deftype`
instance asks `-iface-method` whether its class has the method of a Clojure interface. Since d55afa9c1e7 (the Java
collections answer `count`, `nth`, `get`) that question walked the class's whole line and merged its infos, each time. No
test times it; it was found while the memory check of `pending_write_test` was looked into (the last section).

The repair, `src/vs/interop.vs`: a record whose class declares no such Java interface is answered at once, as before
d55afa9c1e7; for a `deftype` instance the walk is made once per (class, method) and kept (`-views`), a miss too, and
`register-class!` empties it. `test/vs/interop_view_cache_test.vs` holds both.

`vs.interop` is in neither the pair nor the front: the pair stays `a6564d81a53a08e6`. The records were written by
`bin/vs build eve-mint` with a list of this one file: 208 written, 0 refused, `RECORDS-CHECK` 24,304 definitions, stale 0,
doubled 0.

## Times

`bin/vs run`, machine code, 4 cores, nothing else heavy running, turn by turn, three launches each; a number is the median
of nine rounds of 2,000 operations, in ms. The release and the first repaired launches 12:36 to 12:41 PM ET, main and the
repair 12:46 to 12:49 PM ET. The program imports `java.util.ArrayList` and `HashMap`; one without a Java class shows no
difference between the first two columns (12:08 to 12:11 PM ET).

| 2,000 of | released main `958fa00a9e2` | `9edf17551b9`, before | with the repair |
| --- | --- | --- | --- |
| `(swap! a assoc :x i)` on a record | 37.3, 36.9, 37.2 | 84.9, 84.2 | 36.0, 38.7, 37.4 |
| `(assoc record :x i)` | 34.8, 34.8, 35.6 | 76.7, 74.7 | 33.4, 35.9, 36.0 |
| `=` of two records | 144.2, 144.9, 146.8 | 224.7, 219.2 | 144.3, 149.9, 150.1 |
| `=` of two `deftype` instances | 147.7, 152.7, 150.9 | 225.1, 224.7 | 156.5, 159.3, 157.6 |
| `hash` of a record | 173.3, 179.1, 174.4 | 258.7, 258.1 | 179.7, 181.7, 180.2 |
| `hash` of a `deftype` instance | 150.1, 157.0, 153.9 | 193.6, 190.4 | 159.9, 160.8, 160.2 |
| `(conj record [:y i])` | the program ends, exit 134 | 70.8, 70.4 | 36.4, 36.4, 36.3 |

What is left over main is the `deftype` instance's look-up in the kept answers, 2 to 7 % in these launches.

## Tests

79 test files that load `vs.interop`, the new one (45 passed) among them, 12:54 to 1:39 PM ET, up to four at a time: 78 pass; `pkt_a6b_fs_arms_test` has its one known
failure (`docs/maintenance.md`, DIR-WRITE-1), 20 passed, 1 failed. Every count that the runner prints equals the full suite's
of 2026-12-29; for six files run by machine code it prints pass alone. Five more by machine code alone: `host_collections`,
`pkt_a6_interop`, `implements_hook`, `fin_u5_records` and `pending_write`, all pass. Not run on it: `eve_net_atom_iatom`,
`net_walk` and `struct_value_digest`, three long ones that load it too.

## The memory check of `pending_write_test`

In one program with nine other files the test read 79 more live blocks after 2,000 stored records, where it allows 64;
alone it passes. The blocks are finished ones that still wait in the queue. With the queue emptied before each reading the
count grows by 2 over 2,000 `swap!`s, on `958fa00a9e2` and on `9edf17551b9` alike, all 60 readings the same (12:01 to 12:06
PM ET). No memory is held.

## Letters and texts, the change of a61fb59cef8

100,000 ASCII characters or bytes, `bin/vs run`, turn by turn, four launches each, medians of nine calls, 11:17 to 11:21 AM ET:

| | released main `958fa00a9e2` | `9edf17551b9` |
| --- | --- | --- |
| `upper-case` | 75.42 to 77.21 ms | 0.672 to 0.691 ms |
| `lower-case` | 60.00 to 61.18 ms | 0.673 to 0.689 ms |
| `(String. bytes "UTF-8")` | 269.4 to 273.1 ms | 28.3 to 29.2 ms |

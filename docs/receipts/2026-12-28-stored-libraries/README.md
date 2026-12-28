# usermanager's first launch with the library store filled (2026-12-28, ET)

**It failed.** No page; the program ended by itself after 1,410,726 ms. The front refused to write 11 records, linked the
program whole instead, and that program stopped on its first request (`RUN-TRIP form 1 clout.core/assoc-keys-with-groups`).

Tree 3ecb5486b, types on, clean HOME, clean environment, `first-launch-opt3.sh`: `first-launch.sh` with a filled store
copied into the HOME before the clock starts. Nothing was built for this test and no code was changed.

| run | first page |
| --- | --- |
| after-3, empty store (12-27, 11:22 PM) | 555,508 ms |
| empty store again (10:26 AM), which filled the store | 572,300 ms |
| **filled store (10:37 AM)** | **none; ended after 1,410,726 ms** |
| JVM (11:02 AM, quiet machine) | 4,740 and 5,265 ms (11:00 AM, load 3.5: 6,332 ms) |

## Step by step, ms (each run's own `steps` file)

| step | after-3 | empty store | filled store |
| --- | --- | --- | --- |
| seat | 47,576 | 45,039 | 49,071 |
| stream chosen | 8,869 | 10,248 | 9,915 |
| composed | 1,237 | 1,159 | 1,151 |
| files laid out, records read (takes from the store) | 3,017 | 3,013 | 15,076 |
| plan | 41,455 | 42,040 | 39,000 + 82,686 |
| session's input written | 193 | 238 | 38 + 324 |
| session | 296,497 | 299,174 | 78,752 + 90,652 |
| session's answers read | 8,371 | 7,852 | 150 + 621 |
| records written | 49,004 | 53,695 | 7,716, 11 refused |
| records stamped | 3,562 | 3,896 | 4,162 |
| records read again | 11,925 | 11,896 | 11,919 |
| library store | 7,684 | 7,657 | 1 |
| *so far, from the launch* | | *488,019* | *393,359* |
| objects and run list | 47,642 | 57,510 | not reached |
| plan kept | 13,187 | 14,013 | not reached |
| program's start | | 12,758 | not reached |

The filled run had used 393,359 ms before the last three steps. Half of after-3 is 277,754 ms.

## What it says

- The store matched: 150 of 150 files taken (91 third-party, 49 of VS, 10 made for the program's Java classes). 78
  definitions were compiled instead of 5,674.
- The sessions built 432 + 325 = 757 modules, against 789 with an empty store. The store holds a definition's `.wasm` and
  no machine code; what a session has to run is built again.
- A second plan and a second session: the first session named definitions it had not been given (run.vs `reach-harvest!`).
- The refusal: records.vs, A RECOMPILED CALLER GOES HOME. A library function built again while the program's own file is
  compiled belongs to the library's file, and that file is not in this write, because the store had it. Why those
  functions were built again is not known.
- Not measured: how much of the saving is third-party and how much VS's own files (one store held both), and the time
  inside `session` that is module building.

## Stand-ins

The C compiler from a folder on this machine; the database in memory; the store filled by the run before, on the same
machine and at the same folder path. The store finds a file by its path as well as its content, so a user's paths would
not match it as it is built today.

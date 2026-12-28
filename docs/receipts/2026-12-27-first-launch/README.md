# usermanager's first launch as a user has it (2026-12-27, ET)

One script for VS before and after a change (`first-launch.sh.txt`) and one for the JVM (`first-launch-jvm.sh.txt`):
a clean environment, an empty program cache, the first page asked every 200 ms from the moment of the start. Type
analysis is on (no `VS_TYPES`), and the only `VS_*` switch is `VS_CLJ_ROOTS`, the library folders. Same machine, 4 cores.

| what | time to first page | log |
| --- | --- | --- |
| `main` 958fa00a9e2 with its own engine pack, before any change | **no page**: vs ended by itself after 3,169,979 ms | `before-main.log.txt` |
| our branch's work in progress as a pack would carry it (b194850 upon 958fa00a9e2, not pushed) | **no page**: vs ended by itself after 2,015,139 ms | `after-1.log.txt` |
| our branch's work in progress, later the same evening (dca55eb29 upon 958fa00a9e2, not pushed) | **662,598 ms**, HTTP 200 | `after-2.log.txt` |
| the same with the plan step and the records writer changed (3ecb5486b, not pushed) | **555,508 ms**, HTTP 200 | `after-3.log.txt` |
| JVM, three runs | 4,962 / 4,816 / 4,736 ms | `jvm.log.txt` |
| JVM, right after dca55eb29's run and right after 3ecb5486b's | 4,912 / 4,999 ms | `jvm.log.txt` |

`main` stops with `Unable to resolve symbol: enumeration-seq in this context`, in ring.util.response.

The run of our work in progress is void as a time: a build failed with an empty log and the disk was full afterwards. It
was still compiling at that point. In the same log the Java classes did not compile (`javac the seat failed`): two
Clojure types of selmer were taken for Java classes.

Small programs, same conditions (`small-programs.log.txt`, `tiny.sh.txt`): two lines on `main` 95,489 ms, then 1,731 ms;
on our work in progress first no answer in 900,052 ms, after the fixes 47,412 ms, then 57 ms.

In the run at dca55eb29 the first page, the list, the form, a save and the list after it are byte-equal to the JVM's.
What was not as a user has it in that run, and in the `inst-b1`, `ring-b1`, `tiny-b1`, `um1-*` runs: the ready-made C
compiler, which is on no server yet, came from a folder on the machine, so its download time is not real. The data is
kept in memory: the database file the program names is not made.

The later small programs, first launch (`small-programs.log.txt`): two lines 15,724 ms; ring.util.response 102,970 ms
before, 34,030 ms after; instaparse 359,788 ms before, 212,704 and 210,494 ms after. The bar for a step is half, so
instaparse is not met. Known wrong in `um1-a`: `url-encode` of a non-ASCII character prints 16 digits a byte, and a
multipart upload throws.

At 3ecb5486b the pages are equal again; the C compiler came from the local folder again, and a sampler (`samp.py.txt`)
read the process list four times a second. The launch writes its own step times: the compile session takes 296,497 ms of
the 555,508. Instaparse 128,581 ms, ring.util.response 29,706 ms, two lines 15,101 ms. Neither usermanager nor
instaparse is halved against dca55eb29.

What was not clean in the `main` run: other light file checks ran on the machine during its first half hour, and its timer
script was replaced by a second one before the first one's 3,000 s limit. vs itself was not restarted.

The earlier usermanager launch times in these receipts are not comparable with this table: they ran with an engine
folder that has the emitter's jar and classes, with the machine's own C compiler (`VS_HOST_CC=1`), with `VS_SEAT=0`,
and all but one with type analysis off.

Done means: this script logs usermanager's first page on VS no later than the JVM's on the same machine, in three of
three runs.

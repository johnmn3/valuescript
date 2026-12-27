# usermanager's first launch as a user has it (2026-12-27, ET)

One script for VS before and after a change (`first-launch.sh.txt`) and one for the JVM (`first-launch-jvm.sh.txt`):
a clean environment, an empty program cache, the first page asked every 200 ms from the moment of the start. Type
analysis is on (no `VS_TYPES`), and the only `VS_*` switch is `VS_CLJ_ROOTS`, the library folders. Same machine, 4 cores.

| what | time to first page | log |
| --- | --- | --- |
| `main` 958fa00a9e2 with its own engine pack, before any change | **no page**: vs ended by itself after 3,169,979 ms | `before-main.log.txt` |
| JVM, three runs | 4,962 / 4,816 / 4,736 ms | `jvm.log.txt` |

`main` stops with `Unable to resolve symbol: enumeration-seq in this context`, in ring.util.response.

What was not clean in the `main` run: other light file checks ran on the machine during its first half hour, and its timer
script was replaced by a second one before the first one's 3,000 s limit. vs itself was not restarted.

The earlier usermanager launch times in these receipts are not comparable with this table: they ran with an engine
folder that has the emitter's jar and classes, with the machine's own C compiler (`VS_HOST_CC=1`), with `VS_SEAT=0`,
and all but one with type analysis off.

Done means: this script logs usermanager's first page on VS no later than the JVM's on the same machine, in three of
three runs.

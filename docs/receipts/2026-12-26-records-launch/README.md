# A program started from its stored records (2026-12-26, evening ET)

usermanager, one box, 4 cores, every record of the program on disk, process start to first page. Every page of every run
below equals the JVM's. NOT a `vs run`: a private runner over the ready-made default core, 3 workers, all native objects
of the records built beforehand (94 s). The front's own time is not in it.

| first page | rounds |
| --- | --- |
| today's `vs run`, all records on disk, link and boot gone | 1,190.5 s |
| from records, calls bound once at load | 17.5 / 15.4 / 17.7 s (JVM 6.0 / 5.4 / 4.9 s) |
| the same, a second series | 14.2 / 12.8 s |
| with `hash.patch` and `name.patch` emulated by a preloaded hook | 11.8 / 10.5 s |
| with the values of `abnf-parser` and `route-parser` compiled as literals by hand | 6.7 / 5.7 s |
| both | 4.3 / 4.4 s (JVM 4.5 / 4.3 s) |

Storing a definition's value is a proposal, not decided and not built. No patch here has been linked into a pair.

Order on the tree of this commit: load, clo, fnfi, val, hash, name, union, then step3 and host. `tests/` holds the deftests
of the first seven (named `.txt` so that no suite picks them up before the pair that makes them pass).

Logs: `today-all-records-on-disk.log.txt`, `first-page-3-rounds.log.txt`, `first-page-with-fixes.log.txt`.

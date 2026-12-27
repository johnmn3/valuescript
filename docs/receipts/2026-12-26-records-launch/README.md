# A program started from its stored records (2026-12-26, evening ET)

usermanager, one box, 4 cores, every record of the program on disk, process start to first page. Every page of every run
below equals the JVM's. The first table is NOT a `vs run`: a private runner over the ready-made default core, 3 workers, all native objects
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

## The real `vs run`, 2026-12-27, 3:20 AM ET

`vs-run-from-records.series.patch` is the whole series as it ran (30 commits over this tree; the single patches above are
its first seven, `step3` and `host`). The front, the compile image and the ready-made core were made from it one by one,
not as one landed pair. Rounds in `vs-run-rounds.log.txt`, each with the JVM in turn.

| start to first page | `vs run` from records | JVM |
| --- | --- | --- |
| every record on disk; launch file, run list, links and snapshots gone (the state of the 1,190.5 s) | 46.4 / 45.7 / 45.7 s | 5.0 / 4.9 / 4.8 s |
| unchanged, again | 10.7 / 11.4 / 11.8 s | 5.5 / 5.0 / 5.2 s |
| one body edited in the program's own file | 154.6 s | 4.5 s |
| three bodies edited in a library file | RED: rc 1 after 315 s, no page | 5.1 s |

Open: the red library edit; the boot snapshot of the libraries (today's linked launch has it and starts unchanged in
0.8 s); names of private functions made from an address (two sessions can make the same one).

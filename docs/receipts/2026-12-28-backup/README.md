# Backup of the work that was only on one machine (2026-12-28, ET)

Unverified. Not to be merged as it stands. The branch `claude/dreamy-meitner-3h03ct-backup` holds the first-launch work
over `main` 958fa00a9e2; this folder holds what was in no commit: patches, and the scripts and logs of the measurements.
Scripts carry `.txt` so that nothing runs or picks them up. Paths inside them are those of the machine they ran on.

What is known of the branch:

- Its commits up to 902c40668 were made with the commit hook switched off. Tier 1 at 3ecb5486b was RED: `check-symbol-fence`,
  five fixture files that are links on `main` and had become copies. The commit after 902c40668 restores all 32 links.
- `src/vs/main` of the commits after 3ecb5486b is not built into `front.wasm`, and `front.sources` says so.
- The dev image beside the sources holds a newer compiler than the sources of this branch.
- Battery, host smoke, the whole suite and the speed gate were never run on it.
- Measured: usermanager's first page 555,508 ms at 3ecb5486b (JVM 4,999 ms), with the C compiler from a local folder and
  the database kept in memory. Nothing later was launched.

| folder | what it holds |
| --- | --- |
| `g2x/pair/` | the nine patches for the next compiler pair, in order, and their list |
| `g2x/` | the other patches of the compiler, seat and records work, with their test scripts |
| `num/` | the slow number mode: `front-edits.patch`, `front-marker.patch` (never built) |
| `slow/`, `slow-ram/` | the same for the records writer, converted whole on 2026-12-28, and its measurement |
| `launch/`, `bench/` | the first launch's scripts |
| `replay/`, `writer/` | the replays of the compile step and of the writer alone, with their logs |
| `cli/` | the page comparison with the JVM |
| `ram-g2x/`, `ram-rx/`, `more-*/` | what the first sweep missed: patches and scripts, some of them only in memory |

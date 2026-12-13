# Type-system unit 4, step 1 — the records tree under the one host-name table

Measured 2026-12-11, 6:26–6:36 PM ET, on branch `ts/unit-4` at `3a17d0cc2` (main `118cc688a` plus step 1), in the
lane's cloud container. Step 1 moved the release cap check (`vs.toolchain.release/direct-caps`) onto
`vs.toolchain.caps`, the table derived from the kernel ports (`docs/type-system/U4-capabilities.md` §2.2). This receipt
is what that table says about the tree's own records, against the caps bundle the pinned release names
(`release/caps`, 175 files; `release/RELEASE.edn` 0.9.5.65).

## The command

From the tree's root (`vs run` preopens the working directory at `/`):

```
bin/vs run docs/receipts/2026-12-11-type-system-u4-step1/caps_census.vs
```

`caps_census.vs` reads `records/**` and `release/caps/*.caps.edn`, computes every record's reach with
`rel/direct-caps` and `rel/reach` (the functions the cut and the hydrate use), and prints, per namespace, each
capability outside its library's caps file with the first record and path that reaches it. Its output is `census.txt`.
Wall 9m30s, of which read 22.5 s, direct caps 64.4 s, reach 14.4 s; the rest is the compile and the script's own
summing. A commit's tier-1 run overlapped it, so these are not prices.

## What it found

| | |
| --- | --- |
| files under `records/` | 113,810 |
| records | 19,432 |
| records refused as naming an unknown host-bound name | 0 |
| namespaces whose records reach a capability outside their library's caps | 99 |
| of those, namespaces owned by a library | 96 (96 libraries) |
| namespaces owned by no library (no caps file names them) | 4: `eve.crypto-io`, `eve.xxh3`, `java.util.zip.CRC32`, `vs.base.bin` |
| libraries marked not `:dynamic` that name a dynamic Var reach | 0 |

The 96 libraries, by what they lack:

| lacking | libraries | records reaching it |
| --- | --- | --- |
| `wasi:cli/stdout`, `wasi:cli/stderr` | 96 | 5,006 |
| `wasi:io/poll` | 96 | 5,005 |
| `wasi:clocks/monotonic-clock` | 93 | 3,377 |

`vs.core`'s own caps file is one of them: it lists neither stdout nor stderr, with `println` in it.

Every one of these reaches was in the tree before step 1 and passed unchecked. The names that carry them
(`census.txt`, `DIRECT`): `vs.core/rt-write` (50 records name it; stdout, stderr and `wasi:io/streams`),
`Thread/sleep` (25 records; the monotonic clock and `wasi:io/poll`), and `sleep`, `vs.core/rt-write-line`,
`vs.core/println-cap`, `vs.core/num-rand`, `vs.core/rt-nano-time`. They spread through `vs.core`'s plumbing: a
record that calls `deref` reaches `prog-h-future-deref -> prog-h-vfuture-force -> task-loop! -> Thread/sleep`, and
`task-loop! -> task-fire! -> task-run! -> vs.core/rt-write` (`census.txt`, the `java.lang.Math` rows). The reach is
by name over the callee closure, as the release proof computes it; it does not tell an atom's `deref` from a
future's.

`slurp` (9 records), `spit` (1) and `vs.analyzer/rt-slurp` (4) widen no library: every library that names one already
lists the filesystem.

The four unowned namespaces are not step 1's: no caps file named them before it either
(`toolchain/release.vs` `cut-each!` refuses a record whose namespace has no library).

## What it means for a landing

With step 1's `release.vs` and today's caps bundle, the cap proof refuses the tree's own records, so step 1 cannot
reach main alone:

- a cut refuses the first over-caps record in a delta's reverse closure (`rel/verdict`);
- a hydrate recomputes each delta's verdict and refuses the same way, on every machine that has not verified that
  chain before (`rel/verify-release`). `vs upgrade` runs it.

The fix is at the producer, the caps files: `widenings.edn` holds the 96 edits (381 capabilities), written from
`census.txt`'s `WIDENINGS` section, one row per library. The four unowned namespaces need a caps file each, which is
a separate decision (which library owns them); `new-libraries.edn` is the one-file-per-namespace reading, measured in
"The whole move, on a scratch copy" below.

Until this step nothing wrote the `:cap-changes` row a caps move needs: `rel/cap-change-refusals` checked for one and
no verb produced it, so no caps file could move and still hydrate. Step 1 adds the writer:

```
release caps-edit <tree> <edits.edn> <by> <why>
```

It rewrites each named caps file, re-shas `RELEASE.edn`'s `:caps`, and appends one `:cap-changes` row per library
with what was added and removed, who reviewed it and why. It refuses, writing nothing, when the caps files are not the
bundle the manifest pins, when an edit row does nothing (a stale row), or when `<by>` or `<why>` is blank.

What is measured of it. The library functions (`rel/edit-bundle`, `rel/cap-change-rows`, `rel/with-cap-changes`, and
`rel/cap-change-refusals` following a chain of rows) and their test, `a-caps-change-is-an-edit-and-its-rows`:
`bin/vs test test/vs/release_test.vs test/vs/u4_labels_test.vs` printed `VS-TEST: files=2 pass=2 fail=0 walled=0`
(4m09s, 6:40 PM ET).

The tool verb, run 6:44–6:49 PM ET over a scratch copy of `release/` with `widenings.edn` beside it, from the copy's
root (`vs run` preopens the working directory at `/`, so the tree is `/.`):

```
bin/vs run toolchain/release.vs caps-edit /. /widenings.edn "ts/unit-4 lane" "<why>"
RELEASE caps-edit 0.9.5.65: 96 libraries · capabilities added 381 removed 0 · bundle 7e6f048234e56d36 -> 81016beb23abe14b · :cap-changes rows 96

bin/vs run toolchain/release.vs check /.
RELEASE-CHECK: OK 0.9.5.65 · base 503c5facaf94d0e8 · chain 65 · caps libraries 175

bin/vs run toolchain/release.vs caps-edit /. /widenings.edn "ts/unit-4 lane" "again"
RELEASE FAIL: caps edit eve.obj.impl: already has wasi:cli/stdout
```

Exits 0, 0, 1. Wall 2m40s (with the tool's compile), 24 s, 24 s. After the refused third run the copy was unchanged:
96 caps files differing from the tree's, 96 rows in `:cap-changes`.

That run's writer left each rewritten file one blank line shorter than `bootstrap-caps` writes it. The writer now ends
a file as the bootstrap does (`9c8e2c1ce`). The same edit and check re-run with it, 6:50–6:51 PM ET, on a fresh copy:
the same two lines, the same bundle sha `81016beb23abe14b` (the sha is of the maps, not the files' bytes), exits 0 and
0, wall 37 s and 24 s. Against the tree's `release/caps`: 96 files differ, each by its map line alone (one line out,
one line in); 79 files do not differ.

Two costs the coordinator should weigh before choosing when to run it:

- The verified-delta memo is keyed by the bundle's sha (`rel/verify-release`, `vkey`). A caps move at 0.9.5.65 makes
  every machine re-verify all 65 deltas at its next hydrate. The code's own note measured 333 s for five deltas on
  2026-12-09. A refreeze empties the chain, so the move costs nothing there.
- `RELEASE.edn` is rewritten by every cut on main. The move belongs in the landing, not on this branch; this branch
  leaves `release/` untouched.


## The whole move, on a scratch copy (2026-12-11, 10:25–10:39 PM ET)

The coordinator's order (2026-12-11 10:30 PM ET, `ts/mailbox` out/u4.md): the caps move waits for John's
authorization, and `caps-edit` runs on scratch copies only. Until `fc58cc971`, `caps-edit` could not finish the move:
`rel/edit-bundle` refused a library the bundle does not hold, so the four unowned namespaces had no possible home, and
the cut refuses a record whose namespace no library owns (`release.vs:379`). Now an edit naming `:namespaces` creates
the library. `new-libraries.edn` gives each namespace its own library, as `bootstrap-caps` gave the other 175, with the
reach `census.txt` measured for it. `vs.base.bin` reaches nothing, so its library has no capabilities. Which library
owns each is John's ruling; this file is the one-file-per-namespace reading. Its test,
`bin/vs test -v test/vs/release_test.vs`: `PASS vs/release_test.vs (107 passed, 0 failed)` (10:23–10:25 PM ET).

The tree: `release/` and `records/` copied to a scratch directory (6 s, 379 MB), run from its root at `fc58cc971`:

```
release caps-edit /. /widenings.edn …
RELEASE caps-edit 0.9.5.65: 96 libraries (new 0) · capabilities added 381 removed 0 · bundle 7e6f048234e56d36 -> 81016beb23abe14b · :cap-changes rows 96
release caps-edit /. /new-libraries.edn …
RELEASE caps-edit 0.9.5.65: 4 libraries (new 4) · capabilities added 27 removed 0 · bundle 81016beb23abe14b -> fbb0ec6b315dfbd2 · :cap-changes rows 100
release check /.
RELEASE-CHECK: OK 0.9.5.65 · base 503c5facaf94d0e8 · chain 65 · caps libraries 179
release caps-edit /. /new-libraries.edn …        (again)
RELEASE FAIL: caps edit eve.crypto-io: an existing library's :namespaces do not move by a caps edit
bin/vs run docs/receipts/2026-12-11-type-system-u4-step1/caps_census.vs
CAPS-CENSUS: 113813 files · 19434 records · 179 libraries · refused 0 · namespaces over their caps 0 · dynamic mismatches 0 · namespaces owned by no library 0 · read 16815 ms · direct 60766 ms · reach 13847 ms
NO-LIBRARY: ()
```

Exits 0, 0, 0, 1, 0. The widening reproduces the earlier run's bundle sha, `81016beb23abe14b`. 100 caps files differ
from the tracked `release/caps` (96 changed, 4 new). The census ran 9m27s, its compile included.

So the move is two `caps-edit` runs in the landing, and the census then finds nothing over caps and no unowned
namespace. The tracked `release/` is untouched on this branch.

## The move again, over the re-stamped records (2026-12-12, 10:23–10:34 PM ET)

Main moved to `3298335813a` (the re-stamp landing) and was merged into `ts/unit-4` as `0b1b3098a`. Its `release/`
and `records/` were copied to a scratch directory on the box (379 MB), and the same commands were run from the copy's
root, one job at a time under `flock /workspace/bigjob.lock` (VS_AOT_CACHE private to the lane):

```
release caps-edit /. /widenings.edn …
RELEASE caps-edit 0.9.5.65: 96 libraries (new 0) · capabilities added 381 removed 0 · bundle 7e6f048234e56d36 -> 81016beb23abe14b · :cap-changes rows 96
release caps-edit /. /new-libraries.edn …
RELEASE caps-edit 0.9.5.65: 4 libraries (new 4) · capabilities added 27 removed 0 · bundle 81016beb23abe14b -> fbb0ec6b315dfbd2 · :cap-changes rows 100
release check /.
RELEASE-CHECK: OK 0.9.5.65 · base 503c5facaf94d0e8 · chain 65 · caps libraries 179
bin/vs run docs/receipts/2026-12-11-type-system-u4-step1/caps_census.vs
CAPS-CENSUS: 113825 files · 19441 records · 179 libraries · refused 0 · namespaces over their caps 0 · dynamic mismatches 0 · namespaces owned by no library 0 · read 41229 ms · direct 66453 ms · reach 14804 ms
NO-LIBRARY: ()
```

Exits 0, 0, 0, 0. Both bundle shas equal the 2026-12-11 run's, so the two edit files apply to the re-stamped tree as
written, and after them the census finds nothing over caps and no unowned namespace. NOT MEASURED: whether a row of
either file is now wider than the re-stamped records need (the census before the edits was stopped at 8:58 PM ET
for the coordinator's one-heavy-job order, and was not re-run). The census ran 9m46s on a box under other lanes'
load, so it is not a price. The tracked `release/` is untouched; the move waits for John's authorization.

## The table's regeneration tool

`toolchain/caps-table.vs` was committed unrun in `3a17d0cc2`. Its first run, 7:00 PM ET, failed before any work:
`RUN-TRIP form 206 throw {:vs-type "java.lang.RuntimeException", :message "No such namespace: System"}`, exit 1. The
file carries no `{:vs/lang true}`, and under `vs run` a bare `System/exit` is then an unknown alias. `9eb6406c8` requires
`System` by name, as `toolchain/recognize-wasm.vs` does. Run on that commit, 7:09–7:14 PM ET, from the tree's root:

```
bin/vs run toolchain/caps-table.vs check                  (the block as committed)
CAPS-TABLE: OK

bin/vs run toolchain/caps-table.vs check                  (one row, "System/getenv", deleted from the block)
CAPS-TABLE: kernel-labels is stale against the kernel ports (regenerate the KERNEL-TABLE block with table-text): ["\"System/getenv\""]

bin/vs run toolchain/caps-table.vs write
CAPS-TABLE: wrote src/vs/toolchain/caps.vs
CAPS-TABLE: OK

bin/vs run toolchain/caps-table.vs write                  (the block current)
CAPS-TABLE: the block is current
CAPS-TABLE: OK

bin/vs run toolchain/caps-table.vs nope
usage: caps-table check|write|print, from the tree's root (see the ns doc)
```

Exits 0, 1, 0, 0, 2. After the first `write`, `git diff --quiet src/vs/toolchain/caps.vs` passed: the tool restored
the deleted row byte for byte. Wall 2m11s and 1m48s for the two runs that compiled, 21 s, 21 s and 12 s for the rest.

One cost met on the way: the row was deleted while the tree's committed `cap.vs` (step 2, a front source) was newer
than the installed front. On a clean tree the launcher runs the installed front; on that dirty tree it printed
`vs: the front's sources changed; rebuilding it` and the run took 5m30s. A lane that edits a front source pays that
once, at its first run on a dirty tree.

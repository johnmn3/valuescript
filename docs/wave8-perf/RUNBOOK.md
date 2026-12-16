# Wave 8 runbook — how to work on this box (read once, then work)

Box `vm`: 4 cores, 15 GB, shared by five agents and the perf seat. Repo `johnmn3/valuescript`. Integration is
`claude/zealous-lamport-t99phl`; cut your branch from the tip the perf seat names. Plan: `docs/wave8-perf/PLAN.md`
(branch `perfc/wave8-scope`; `git show perfc/wave8-scope:docs/wave8-perf/PLAN.md`). Conduct: `CLAUDE.md` in the tree.

## Rules that are not negotiable
- Product code is `.vs`. Write no JavaScript, no bash or Python in the pipeline. `scripts/vs-wasm-leg` is frozen.
- Push only to `perfc/<your-unit>`. Never to integration, main, or anyone else's branch. Never force-push. The perf
  seat merges. Vendored `vendor/eve` and cohost are never edited.
- eve's memory model (`docs/memory-model.md`): never zero reused memory, no arenas beyond rule 12's four conditions,
  free lists out-of-band, reclamation is THE TALLY. A change to it is proposed with a measured prototype, not landed.
- No capability check on a hot path. No model names in commits. Times in US Eastern.
- A number without its receipt is not a number: machine, load, commit, command, run count. Receipts are committed
  as `.txt` under `bench/perfc/runs-<date>/` — the tree ignores `*.log`.
- Re-derive a defect at your pin before fixing it. Fix at the producer. Never weaken or skip a test.

## The loop
1. **Gate by hand first.** Write the shape your change should emit as an ordinary `.vs` program and time it on the
   shipped pair. If the hand shape does not hit your bar, the change will not either — stop and report.
2. Edit the form. Corpus files (`src/vs/{reader,ir,analyzer_scope,macros,analyzer,core,jit_wasm,compiler_utils}.vs`,
   `src/vs/jit/*`, `src/vs/wasm/{backend,encode}.vs`) are compiled into the pair: an edit needs records and a pair.
3. Records: `/home/user/bin/vsbuild build <your-tree> --plan` shows the stale set and its family;
   `/home/user/bin/vsbuild build <your-tree>` harvests corpus files and must end `stale 0 · doubled 0` (~14 min).
4. **One probe pair a unit**, after the gate: `/home/user/bin/vsbuild build <your-tree> --link <work>` (~11–13 min)
   writes `<work>/link/byform.wasm`. Kernel ports (`src/vs/kernel/wasm/*.vs`) add `--kernel` (a kernel rebuild; no
   price measured on this box — report its wall time as the first line of your receipt).
5. Run against your pair: `VS_ENGINE=wasmtime VS_MESH_RUN_CACHE_SKIP=1 VALUESCRIPT_PATH=<work>/link/byform.wasm
   VALUESCRIPT_CORE_PATH=<tree>/src/vs/kernel/wasm/valuescript-core.wasm bin/vs run|test …`. Tests: `bin/vs test -v
   <name>` with `VS_TEST_TIMEOUT=600`.
6. Commit sources + records + test + receipts, push your branch, report.

## Heavy jobs are serialized; probes are not behind them
**CORRECTED AGAIN 2026-11-30 1:15 PM ET:** a harvest (`vsbuild build <tree>`), a `--plan` and a `--link` each use ONE core
(measured: user ≈ real, 13–14 min and 10–11 min), so `vsbuild` no longer puts them behind the box-wide lock: three run
at once. Only `--kernel` builds and `eve-mint` (4 jobs) take the heavy lock. Before this fix single-core jobs queued behind
each other — a `--plan` waited 34 minutes and a link 85. Nothing to change in how you call `vsbuild`.
`vsbuild` takes a box-wide lock; so must any other job that uses MORE THAN ONE CORE (a mint, a link, a sitting):
prefix it with `/home/user/bin/heavy`. Run heavy jobs in the background with a log.
A single-thread run — `bin/vs run` / `bin/vs test` / `bin/vs compile` on the wasmtime leg — goes through
`/home/user/bin/probe <command…>` instead: two may run at once and they never queue behind a build (CORRECTED
2026-11-30 10:45 AM ET: the first rule sent every probe over 60 s through the build lock, and agent P2's runs waited
2–26 minutes there). A probe timed while a build runs is noisy: put `cut -d' ' -f1-3 /proc/loadavg` in the receipt.
Never run Bazel. Never raise a timeout to "let it finish"; a job at twice its usual time is a diagnosis.

## Traps already paid for
- `VS_ENGINE=wasmtime` always: the native front rebuilds itself for 16 minutes when its sources differ. The
  wasmtime leg has no `build` verb — use `vsbuild`.
- The run cache serves the first compile of a program to every later run of it, whatever pair you name:
  `VS_MESH_RUN_CACHE_SKIP=1` on every run. `--max-threads N` > 1 compiles with the BUILDER (`VALUESCRIPT_PATH`).
- `vsbuild build --dev-image` overwrites tracked `src/vs/kernel/wasm/valuescript-dev.*`: copy the image out, then
  `git checkout --` those three files. Never commit them, nor the shipped pair.
- `src/java/**` and everything in `toolchain/eve-closure.txt` is the eve family, served from RECORDS: an edit needs
  `vsbuild eve-mint <tree> <tree>/toolchain/eve-closure.txt <tree>/records <work>` with
  `VS_CLI_SESSION_IMAGE=/home/user/di-landed/f7a16406d0478f27-b5ccd216bf310933/byform.wasm`.
- A number from `Integer/parseInt` / `Long/parseLong` is off the fast path (being fixed): take sizes with
  `parse-long` in probes.
- `PAR` and `F6` are on by default; a "fused" claim is measured on the default switches, at one worker and at four.
- wasmtime's `--profile=guest` writes nothing for these modules. Stacks: `--profile=perfmap` + gdb samples;
  the script and the kernel-name matching by code size are in `bench/perfc/runs-2026-11-30/w8-stacks.txt`'s header
  commit (ask the perf seat for `sample.sh`).

## The scoreboard every unit is graded on
`test/perf/scoreboard/prim_rows.clj` — 31 ordinary operations. VS: `VS_ENGINE=wasmtime VS_MAX_THREADS=1 … bin/vs run
test/perf/scoreboard/prim_rows.clj 100000`. JVM column (this box, Clojure 1.12 / JDK 21): `bench/perfc/runs-2026-11-30/
w8-prim-jvm-1.txt`; re-run with `cd <empty dir with deps.edn {}> && clojure -M -i <tree>/test/perf/scoreboard/prim_rows.clj
-e '(scoreboard.prim-rows/-main "1000000")'`. State the rows you expect to move, and by how much, BEFORE you build.

## Report shape (your final message, ≤ 250 words)
Unit · branch @ full sha (ls-remote verified) · bar met / not met · before → after rows with command, load, run
count · tests with their `VS-TEST:` lines · what is NOT done · the one decision you need, if any.
Token discipline: read the files and line ranges your brief names; do not survey the repo; do not re-measure what
the plan already measured unless your change depends on it.

## Very large jobs: the venues (bilbo, frodo)
John, 2026-11-30: the agents may use bilbo and frodo for very large jobs. There is no ssh; a venue job is FILED and
Toby's job agent runs it (`git show origin/toby/bazel-plan:docs/bazel-plan/JOB-QUEUE.md` is the whole mechanism).
Use a venue for a kernel rebuild + link, a full bench sitting, anything this 4-core box would hold its lock over
for more than ~20 minutes. Keep hand gates, probes and records checks here.
To file one: commit everything the job needs on your `perfc/<unit>` branch (a script it needs is committed first —
and it is a `.vs` program or the repo's own tool, not new bash), push, verify by `git ls-remote`, then post ONE
entry with `/home/user/bin/mbpost <entry-file> "<unit>: JOB REQUEST"`, in exactly this shape:

    ## <unit> (wave-8 agent) — JOB REQUEST for Toby — <time ET>
    What runs: <the exact command, self-contained>
    Staged from: johnmn3/valuescript · <branch> · <full sha, ls-remote verified>
    Needs: <venue class: cores, RAM> · <expected duration and its basis> · <tools on PATH: wasmtime 45.0.1, wabt 1.0.39 …> · <inputs>
    Outputs: <what it produces and where it lands: files committed back to the branch, a log, a table>

Then carry on with what does not depend on it; the result comes back through the perf seat. One venue job a unit at
a time. A job that would finish here in a few minutes is never filed.

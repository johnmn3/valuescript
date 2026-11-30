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

## Heavy jobs are serialized
`vsbuild` takes a box-wide lock; so must any other job over ~60 s or over one core: prefix it with
`/home/user/bin/heavy`. Run heavy jobs in the background with a log. One probe run at a time otherwise.
Never run Bazel. Never raise a timeout to "let it finish"; a job at twice its usual time is a diagnosis.

## Traps already paid for
- `VS_ENGINE=wasmtime` always: the native front rebuilds itself for 16 minutes when its sources differ. The
  wasmtime leg has no `build` verb — use `vsbuild`.
- The run cache serves the first compile of a program to every later run of it, whatever pair you name:
  `VS_MESH_RUN_CACHE_SKIP=1` on every run. `--workers N` > 1 compiles with the BUILDER (`VALUESCRIPT_PATH`).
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
`bench/perfc/prim_rows.clj` — 31 ordinary operations. VS: `VS_ENGINE=wasmtime VS_WORKERS=1 … bin/vs run
bench/perfc/prim_rows.clj 100000`. JVM column (this box, Clojure 1.12 / JDK 21): `bench/perfc/runs-2026-11-30/
w8-prim-jvm-1.txt`; re-run with `cd <empty dir with deps.edn {}> && clojure -M -i <tree>/bench/perfc/prim_rows.clj
-e '(perfc.prim-rows/-main "1000000")'`. State the rows you expect to move, and by how much, BEFORE you build.

## Report shape (your final message, ≤ 250 words)
Unit · branch @ full sha (ls-remote verified) · bar met / not met · before → after rows with command, load, run
count · tests with their `VS-TEST:` lines · what is NOT done · the one decision you need, if any.
Token discipline: read the files and line ranges your brief names; do not survey the repo; do not re-measure what
the plan already measured unless your change depends on it.

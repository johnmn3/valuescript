# JOB (box): the release's boot manifest — apply, compile the release tool, re-pin, test, commit as one

Agent B, 2026-12-07 (ET). Branch `disp-1207/b-loader`. Not committable in a session without the engine: an edit of
`toolchain/release.vs` or `src/vs/toolchain/release.vs` stales `toolchain/release.pin`, and tier 1
(`check-release-pin`) refuses the commit until the tool is recompiled and re-pinned.

## What the patch fixes (the producer of the boot manifest a hydrated release walks)

`release-boot-manifest.patch` (applies clean on `disp-1207/b-loader` at the commit that adds this file):

- `rel/fold` appended `<entry> fn <name>` for EVERY entry a delta wrote — its record, deps and built/ stamps included,
  all as `fn`, none with an arm — and `release base` wrote no boot manifest. So a hydrated base + delta gave the loaders
  no row they could name, and a fresh boot answered the old bodies (or failed compiling a `record` file as wasm).
- Now: `rel/record-boot-rows` (one row per `.wasm` module line, `<entry> <fn|form> <name> [<arm> [<fname>]]`, the arm
  and fname from the record's own `arity=`/`rest=1`/`fname=`), `rel/base-manifest` (core.vs's records, write_manifest's
  order), and `rel/fold` (per delta: drop superseded rows, append the delta's records' rows; non-module rows dropped).
  `delta.manifest` is unchanged. Tests: `test/vs/release_test.vs` `boot-manifest`. Doc: `docs/release-model-PLAN.md` §3.5.

## Steps (heavy.lock; one build)

```bash
git apply docs/image-runner/b1/release-boot-manifest.patch
```
```bash
bin/vs test test/vs/release_test.vs
```
```bash
bin/vs compile toolchain/release.vs -o /tmp/release.wasm
```
```bash
toolchain/release-pin /tmp/release.wasm
```
```bash
git add src/vs/toolchain/release.vs toolchain/release.vs test/vs/release_test.vs docs/release-model-PLAN.md toolchain/release.pin
```
Then commit (tier 1 must pass), and `bin/vs release push` publishes the tool blob (fast-forward only; integrator's step).
Done bar: `release_test` all pass including `boot-manifest`; `check-release-pin` PASS; after `bin/vs hydrate`, the
layout's `META-INF/vs/image.manifest` holds only `.wasm` rows, and the delta's fn rows carry their arms.

## Known gap (named, not fixed here)

vs.core's records carry no `arity=` (0 of 2,826 on main; harvested namespaces do, e.g. `eve.type-readers`), so a
vs.core definition changed by a delta boots loaded but UNNAMED — the loaders name only rows with an arm (naming
without the arity reads a 2-arity publication as multi-arity: REPORT §2m fix 2). The arity comes from the session's
`A` rows into `records write` (`src/vs/toolchain/records.vs` ~1956); for core forms none is written. That producer is
the session's.

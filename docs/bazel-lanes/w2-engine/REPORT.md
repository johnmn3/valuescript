# W2-B lane report (engine B core)

## What landed

- Branch `claude/bazel-w2-engine`. Parent of this derive-split + report filing is `88c9bc3ef50d0fb33c551f5c2568c86018beafb8`. Cut from `db4f8f98266c59265d7457b0a956b46f9ab2db7c`. The tip sha is this commit; confirm with `git ls-remote origin refs/heads/claude/bazel-w2-engine`.
- Files:
  - `src/vs/build_engine.vs` — engine B core, IMPL-PLAN §3.4 steps 1–3 (graph atom, dirty-set, pruning, action plan, Bazel-shaped action log) plus incremental unit-graph maintenance (`apply-var-edit`, `index-unit-graph`). No action execution. `derive-unit-graph` is the shape-only path (units, edges, `:vars`); edit indexes are built by `index-unit-graph`, not inside derive.
  - `test/vs/build_engine_test.vs` — synthetic graphs + exact pruning + miniature VS-leg + incremental-equals-full + pruning-after-incremental.
  - `test-fixtures/build/mini/` — plan §4.2 miniature (mini.core .cljc, mini.app VS-only, mini.unused, plus Java/Python/Go legs for later waves).
  - `toolchain/build-engine-dp1.vs` — DP-1 harness in pure VS, reading the records var graph (defs + deps) read-only; default invoke is `run-dp1-inc`, which times load, derive, and index separately.
  - `docs/bazel-lanes/w2-engine/REPORT.md` — this report, committed on the lane branch (see Corrections).
- Path: plan §2.1 `src/vs/build_engine.vs` / `vs.build-engine` (brief named `src/vs/toolchain/build_engine.vs`; banked as drift).
- W1-A / W1-B were treated as absent in the brief for this turn; local seams `local-unit-digest` and `local-action-key` match W1-B's map shapes (`:key-seam :local`). Those branches now exist (`claude/bazel-w1-model` @ becf669238, `claude/bazel-w1-keys` @ fa9ac42491) and were not merged so this branch stays lane-files-only until compose.

## Incremental unit-graph maintenance

`apply-var-edit` takes the prior graph plus a put map (var-id → new dep set, or nil to remove) and updates only the touched vars' membership, referrers, and per-unit outgoing edge counts (`:edge-n`). New units are created when a put introduces a def in a namespace that had none; empty units and their edges are dropped. There is no full re-derive. The unit-level shape (`:units`, `:deps`, `:dependents`, empty sets dropped) equals `derive-unit-graph` of the updated `:vars`.

`derive-unit-graph` stores `:vars` so a later edit can start from the prior graph. `:members`, `:referrers` and `:edge-n` are attached by `index-unit-graph` (idempotent; `apply-var-edit` calls it when they are missing). That split is the producer fix for the 4,509 vs 16,402 ms gap (see below).

## Gate evidence

Tools: wasmtime 45.0.1 (83166ba31 2026-06-05) at `/home/box/.local/bin/wasmtime`; `bin/vs` 0.0.1 → `scripts/vs-wasm-leg`; `VS_ENGINE=wasmtime`. `vs-aot` is not on PATH; tests used `bin/vs`, the same wasmtime-leg route W1-A used to meet its gate.

Command (06:33:36 ET, load1 1.75, nice 19), same as previous runs, on the tree in this commit (derive/index split):

    VS_ENGINE=wasmtime bin/vs test -v 'test/vs/build_engine_test\.vs$'

Result:

    PASS    vs/build_engine_test.vs  (75 passed, 0 failed)
    VS-TEST: files=1 pass=1 fail=0 walled=0

The 75 includes the earlier gate (synthetic graphs, exact pruning, miniature VS-leg) plus `incremental-equals-full` (adds, removes, cross-unit edge moves, unit creation, unit deletion, mixed batch) and `pruning-after-incremental` (edit-the-leaf pruning stays exact after an incremental add in the leaf unit; a newly added dependent unit is planned). Unrelated units are not planned.

Earlier confirmation: 75 passed, 0 failed at 06:19:09 ET, load1 2.48, on the tree committed as `88c9bc3ef50d0fb33c551f5c2568c86018beafb8`. Before incremental tests: 46 passed, 0 failed at 05:49:11 ET load1 3.86 and 06:02:06 ET load1 1.74, tree then committed as `afaa3a626cd8a0241350fb77913606d728a1d23b`.

Pruning is exact: edit a leaf form, the plan equals that unit plus its true dependents (chain, unchanged-digest prune, diamond, and the miniature VS leg).

## DP-1 measurement (full re-derive, already filed)

Harness: `toolchain/build-engine-dp1.vs`. The var graph is the tree's records, read-only: 18,634 definition directories under `records/`, each `deps` file listing that def's var references (90,967 edges). The analyzer and the records format were not edited. Records-namespace `_` (2,783 defs whose names have no slash) is kept as `_/name` so those defs are one unit, not one unit per def; bare dep lines resolve to `_/name` when that def exists.

DP-1 full-derive run (06:06:28 ET): `VS_ENGINE=wasmtime bin/vs run toolchain/build-engine-dp1.vs`, wasmtime 45.0.1, `bin/vs` 0.0.1, nice 19. Graph load from records took 8,709 ms (under 60 s). `/proc/loadavg` is not preopened by `vs run`; load1 was sampled into `dp1-loadavg` in the cwd at start (2.13) and read on every row. That file is not committed. Tree: shape-only `derive-unit-graph`, later committed as `2b518b6881ed23afce5539e75c8ab9ec43a4bc4e`.

Lexicographic prefixes of all defs (the first names are mostly isolated; edges appear as the cut grows):

```
batch_size	n_vars	n_units	n_edges	cost_ms	load1
16	16	6	0	1	2.13
32	32	6	0	3	2.13
64	64	6	0	5	2.13
128	128	11	0	8	2.13
256	256	11	0	13	2.13
1024	1024	11	0	44	2.13
4096	4096	42	9298	493	2.13
16384	16384	175	79043	3663	2.13
18634	18634	181	90967	4509	2.13
```

`vs.*` slice (11,101 defs in the 23 `vs.*` record namespaces — the VS sources; two full-slice rows are the 16384 and all-capped sizes):

```
batch_size	n_vars	n_units	n_edges	cost_ms	load1
vs:16	16	1	66	3	2.13
vs:32	32	1	170	7	2.13
vs:64	64	1	335	15	2.13
vs:128	128	1	768	30	2.13
vs:256	256	2	1793	64	2.13
vs:1024	1024	2	10039	309	2.13
vs:4096	4096	7	30049	854	2.13
vs:11101	11101	23	56414	2572	2.13
vs:11101	11101	23	56414	2606	2.13
```

Decision (unchanged): a full re-derive of the unit graph from the real var graph each batch is too expensive for the fast loop — 4,509 ms for 18,634 defs / 181 units / 90,967 edges (2,572–2,606 ms for the 11,101-def `vs.*` slice). Do not close DP-1 on "re-derive the whole tree per batch." Keep derivation as the method (the default) but apply it incrementally to the vars a batch actually touches. An analyzer unit-graph export is not warranted on these numbers. The analyzer is not edited.

## The 4,509 vs 16,402 ms derive gap

Filed numbers, same 18,634-def / 181-unit / 90,967-edge records graph, same `derive-unit-graph` name, same tools (`VS_ENGINE=wasmtime`, wasmtime 45.0.1, `bin/vs` 0.0.1, nice 19):

- 4,509 ms at 06:06:28 ET, load1 2.13, tree later committed as `2b518b6881`. `derive-unit-graph` built only units and edges (the last row of `run-dp1`).
- 16,402 ms at 06:21:21 ET, load1 1.97, one-time `derive_ms` of `run-dp1-inc`, tree later committed as `88c9bc3ef50d0fb33c551f5c2568c86018beafb8`. After that commit, `derive-unit-graph` also built `:members`, `:referrers` and `:edge-n` for incremental edits.

Fresh repro at `88c9bc3ef50d0fb33c551f5c2568c86018beafb8` (06:27:07 ET, load1 1.77, load_ms=9,108, defs=18,634, edges=90,967). The shape-only algorithm is an in-harness copy of the 2b518b `derive-unit-graph` (`eng/add-unit` / `eng/add-dep` / `eng/ns-of`); the current function and the three index passes are the 88c9bc3 producer. Two runs of each:

```
phase                         cost_ms  load1
derive-unit-graph-current-1   16123    1.77
derive-shape-2b518b-1          4644    1.77
members-index                  1325    1.77
referrers-index                5121    1.77
edge-n-of                      5199    1.77
derive-unit-graph-current-2   15999    1.77
derive-shape-2b518b-2          4550    1.77
units_current=181  units_shape=181  edge_n_current=yes  edge_n_shape=no
```

Shape 4,644 + 4,550 ms matches the filed 4,509 ms (within a few percent; not a different graph). Current 16,123 + 15,999 ms matches the filed 16,402 ms. Shape + the three index passes = 4,644 + 1,325 + 5,121 + 5,199 = 16,289, which equals the current derive (16,123) to measurement noise. This is not run-to-run noise and not a different function: `derive-unit-graph` itself was doing the extra index work.

Fix at the producer: `derive-unit-graph` is the shape-only path again (it still associates `:vars`, which is the input map — not an index walk). `index-unit-graph` builds `:members`, `:referrers` and `:edge-n` once. `apply-var-edit` calls `index-unit-graph` when those keys are missing.

## DP-1 measurement (incremental edits, after the split)

Same harness, same records graph, default invoke `(run-dp1-inc "records")`. Run 06:35:14 ET, `VS_ENGINE=wasmtime bin/vs run toolchain/build-engine-dp1.vs`, wasmtime 45.0.1, `bin/vs` 0.0.1, nice 19, host loadavg 1.27 1.85 2.17, on the dirty tree with the producer split (this commit). `dp1-loadavg` written in the cwd at start (1.27) and deleted after; not committed. Load, derive, and index are printed separately and are not included in the per-edit rows.

One-time (not per-edit):

```
one_time	load_ms=26973	derive_ms=4707	index_ms=12075	defs=18634	units=181	load1=1.27	root=records
```

`derive_ms=4,707` is back in the filed 4,509 / repro 4,550–4,644 band — the regression in `derive-unit-graph` is gone. `index_ms=12,075` is the one-time incremental index (matches the repro sum 1,325+5,121+5,199=11,645, within a few percent) and stays outside the edit loop. Records load was 26,973 ms this run vs 8,709–9,108 ms earlier; that is the records walk, not derive, and is consistent with a colder cache (load1 was 1.27, lower than the earlier runs).

How the batches were picked: first N of each namespace's sorted def names in `vs.core/`, `vs.analyzer/` and `vs.macros/`. 1 = the first `vs.core` def; 4 = 2 core + 2 analyzer; 16 = 8 core + 4 analyzer + 4 macros; 64 = 32 core + 16 analyzer + 16 macros. Each edit is a small, realistic dep change (`flipped-deps`): add `vs.macros/defn-core` if missing, else `vs.analyzer/sq-normalize`, else drop the first dep. The first names in each batch were `vs.core/-atom-check!`, `vs.core/-atom-or-volatile?`, `vs.analyzer/__vs-defMeta`, `vs.macros/-acc-from`.

Per-edit cost (edit only; graph already loaded, derived, and indexed):

```
batch_size	cost_ms	load1	defs
1	5	1.27	vs.core/-atom-check!
4	9	1.27	vs.core/-atom-check!,vs.core/-atom-or-volatile?,vs.analyzer/__vs-defMeta,vs.analyzer/__vs-jsConcat
16	24	1.27	8 vs.core + 4 vs.analyzer + 4 vs.macros (see log for the 16 names)
64	87	1.27	32 vs.core + 16 vs.analyzer + 16 vs.macros (see log for the 64 names)
```

These match the 5 / 9 / 25 / 88 ms table filed at `88c9bc3` (load1 1.97). Incremental derivation still fits the fast loop. A one-def edit is 5 ms; 16 defs across three namespaces is 24 ms; 64 defs is 87 ms. That is one to two orders of magnitude below the 4,509–4,707 ms full re-derive, and well under a second even at 64. Typical edits (1–16 defs) are 5–24 ms and belong in the edit loop. The records load, the ~4.7 s derive, and the ~12 s index stay outside that loop. No analyzer export is warranted on these numbers.

(An earlier incremental probe that rescanned every member of a touched unit measured 322 / 612 / 736 / 778 ms for the same 1 / 4 / 16 / 64 batches, dominated by rebuilding `vs.core`'s outgoing edges from all 2,807 members. That implementation was replaced by per-var `:edge-n` counts before the `88c9bc3` filing; only the 5 / 9 / 24–25 / 87–88 ms table is the result of record.)

## Records

New namespace `vs.build-engine`: source + test only, no records (W0-B ruling). Not harvested.

## Corrections banked

- Base: brief step zero expected `f739af1e`; work is on `db4f8f98`. Discriminator: `db4f8f98` is the docs-only C7-STATUS.md change, parent `f739af1e`.
- Path: brief `src/vs/toolchain/build_engine.vs` vs plan §2.1 `src/vs/build_engine.vs`.
- Test path: gate line `test/vs/build_engine_test.vs` vs plan §4.1 `test/vs/build/build_engine_test.vs`. Test follows the gate line.
- `test-fixtures/build/` is ignored by the repo's `build/` gitignore entry; the fixture is force-added.
- Report path: W2-B brief names `~/workspace/bazel-vs-impl/lanes/engine/REPORT.md` (a workspace file on Toby's machine). Plan README (`toby/bazel-plan` @ 5334ddf6, `docs/bazel-plan/README.md`) says paths that name Toby's `lanes/` directories are filed in the lane's mailbox/report channel and mirrored by Toby; it does not name an in-repo path. This report is committed at `docs/bazel-lanes/w2-engine/REPORT.md` as specified when the plan leaves the repo path unspecified, and a copy is kept at the workspace lane path.

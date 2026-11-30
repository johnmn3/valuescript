# `vs -e` warm start: from ~0.7 s to ~10 ms

John, 1:58 PM ET 2026-11-30: "We're doing something wrong there. That should be ms. We're not caching our compilation correctly."

Base: integration `claude/zealous-lamport-t99phl` @ 6aff6fd6b5. Box: 8 cores, shared, load noted on every receipt.

## Before (01-before.txt, 02-before-trace.log)

Warm `bin/vs -e '(+ 1 2 3)'` on the native front, 2:08 PM ET, load 50-61: **615-743 ms** (8 runs). `vs --version` (the front's boot alone): 166-184 ms.

One traced run (an LD_PRELOAD exec/spawn logger, trace-shim.c; strace/perf are not on the box), 784 ms at load ~50:

| step | ms |
|---|---|
| bash bin/vs + vs.c (front manifest check) | 4 |
| front boot, plan, table-ctx, check-env, scratch e.vs, eval-text, until `getconf` | 361 |
| `compile-file`: compose, compile-cache key, compile-cache HIT, copy the 3 MB threads module out, write a run-mesh entry | 353 |
| vs-embed-native mesh run (incl. `vs-aot --build` re-keying the new module path, 29 ms) | 62 |

## Root cause (00-run-mesh-dead-entries.txt)

`-e` writes the form to a fresh scratch dir (`/tmp/vs-e.<unique>`), and run-program's eval copies it to another (`/tmp/vs-eval.<unique>/e.vs`). The mesh run cache (`<cache>/vs/run-mesh/<key>`) is keyed by **the program's absolute path** and its switches include **`VS_SOURCE_DIR=<the scratch dir>`**, so an `-e` entry can never hit: every warm `-e` paid the front's whole compose + compile-key + compile-cache copy, and wrote one more 3.5 MB entry no run reads (25 such `%tmp%vs-eval.*%e.vs` entries were on the box).

## Fix (producer: the front's -e path and the native `vs` command)

THE -e ENTRY, `<cache home>/vs/run-e/<sha256("vs-e-v1\n" vsroot "\n" pwd "\n" form)>`:

- `src/vs/main/run.vs` (vs.main.run): `eval-form-run` looks the entry up before any compile (hit: run the threads module, no compose/key/copy); on a miss `mesh-run` keeps the entry (`run-e-put!`) instead of a dead run-mesh one. The entry holds prog.threads.wasm (+ .tcb.json, .names), `paths`/`stats` (builder, core, core index, loader, the front, the form's library chain, scripts/eval-render.vs, by stat signature — the run cache's rule), `env` (every switch the compile reads, NAME=VALUE) and `embedder`. Output printing factored into `eval-bb-out!` (unchanged behaviour).
- `spike/chicory-selfhost/aot/vs.c`: after the front-current check, `vs -e '<form>' [-q] [-- args]` with a standing entry runs the module on the embedder directly (same argv, VS_MESH_PREOPEN, same bb-style printing, same exit code) — the front never boots. Anything else (miss, VS_WORKERS=1, a cache off, an unknown option) goes to the front unchanged.
- `src/vs/main/front.{wasm,names,sources}`: the seed refreshed (rebuilt by the new front: byte-identical fixed point; a fresh cache adopts it).
- `bazel/gen/{keys.edn,gen.manifest}`: regenerated with build-starlark (the vs.main.run key).

## After (05-after.txt, 06-after-trace.log)

3:02 PM ET, load 10.7: **9-11 ms** for 8 of 10 warm runs (75 and 131 ms for the first two). Traced: bash 1 ms, vs.c 3.3 ms, embedder run 4 ms — 7.4 ms total.

Miss with the compile cache warm: 150-350 ms (the old path minus the dead entry). Cold compile: unchanged.

## Correctness (03-correctness.txt, 04-invalidation.txt)

Seven forms (println, nil, def, do, trailing newlines, a throw, `*command-line-args*` with `-- a b`) give the same stdout, stderr and exit code with the cache off, on a miss and on a hit. Touching scripts/eval-render.vs, flipping VS_SOURCEMAP, or another cwd each miss once, then hit. VS_WORKERS=1 keeps the front's one-worker path. No run-mesh entries are written by `-e` any more.

Limits: one entry per (tree, cwd, form) — flipping a switch back and forth recompiles each time (the compile cache still hits). The entry follows files by stat signature as the existing run caches do (a new library file shadowing an earlier root is not seen).

## Checks (checks.txt, checks-base.txt, regen.txt)

check-build-gen-fresh PASS (after the regenerate), check-caps-drift GREEN (379 artifacts), check-build-lock GREEN, records stale 0 · doubled 0. Suites: see 07-suites.md (main_test and eval-parity are still owed on a box with the native toolchain).

## Box note

A front rebuild or `vs compile -o` into a different mount than TMPDIR fails ("cannot write …", the compile renames across file systems: /tmp is /dev/vdc, /home/box and /workspace are /dev/vdb). Worked around here with TMPDIR on the destination's mount; the fix (copy on EXDEV) belongs to vs.main.build compile-file*.

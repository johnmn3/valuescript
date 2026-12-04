# Batch C, C2: the -e cache and R6 folded in (2026-11-30, jolt-clj-body)

Coordinator 3:40 PM ET, John 3:41 PM ET: this seat owns C2 and C3 of Release 2. C2 adds
bazel-grok/jolt-clj-body-vs-e-cache with its test, and R6 once ds-lanes posts it green. C3 rebuilds Batch C on the
tip after Toby lands A and B. **C3 has not started**: it waits on that tip.

The box was restored at about 3:57 PM ET, and the local merge of the -e cache was lost (nothing had been pushed past
87cb312c43). The work was redone from a fresh clone. The restored box had no JDK and no sqlite3.h at first. Both were
installed (JDK 21; `libsqlite3-dev`), and the native launcher was built from this tree (`src/engine/aot/out`).
Every receipt below is from the native front, with `XDG_CACHE_HOME=/var/tmp/batch-c/seed1` (fresh at 16:21 ET) and
`TMPDIR=/var/tmp/batch-c/tmp`.

## Merged on top of b34bc0fd46 (first parent)

| commit | what |
|---|---|
| 89d85a7b34 / 87cb312c43 | R4 release/r4-dist @ fdc0270c51 (walk 6 green); bazel/gen regenerated |
| 7d0b5dd406 | bazel-grok/jolt-clj-body-vs-e-cache @ 20f08ffcd0, resolved to the R1 thread model (below) |
| bec0d82b13 | front seed re-minted from this tree (front.wasm fb499db9acc1a0ca, 7,035,851 B; 1144 s on a fresh cache; front.sources bad=0) |
| 962b0ce926 | vs-e-cache @ 6c1131edd5 (receipts only: 07-suites) |
| 25868c2d3e | bazel/gen regenerated (build-starlark 55, stamp 78d0fb6d2039); check-build-gen-fresh PASS both halves |
| 7792c13c8d | R4 @ 93e28364b3 (docs only: walk-6 receipt, records 18745/0/0) |
| af6bef3dde | R6 release/r6-examples @ 9734e379eb (ds-lanes GREEN 17:30 ET, 2e9baf521f) |
| 44af1e1d90 | bazel/gen regenerated (stamp 12e8b540bdfb); check-build-gen-fresh PASS both halves |

The -e cache under the R1 thread model: `eval-form-run` reads `run-workers` (a thread a core, capped by
VS_MAX_THREADS; VS_WORKERS refused), and it no longer sets VS_WORKERS. `aot/vs.c eval_fast` counts threads the same way.
It leaves VS_WORKERS and a malformed cap to the front, which refuses them with the documented words.

Not merged: R7 (not in Release 2). Also not merged: R6's later commits ce496ff69e and 049f7f7766 (docs/examples/app-*,
docs/examples/installer, JOB-R6-2). ds-lanes is walking those separately on a remote venue, so they are **pending** and not part
of this gate.

## The -e cache's test on this tree (e-parity.txt, e-timing*.txt)

- Parity: seven forms give the same exit code, stdout and stderr with the cache off (VS_RUN_CACHE=0), on a miss, and on
  a hit. The forms are println, nil, def, do, trailing newlines, a throw (rc 1), and `*command-line-args*` with `-- a b`.
  Result: 7/7 PARITY.
- Invalidation: touching scripts/eval-render.vs gives one miss (753 ms), then a hit (52 ms). VS_SOURCEMAP=0 gives one
  compile, then a hit (45 ms). Switching back gives one miss (727 ms).
- Thread model: VS_MAX_THREADS=1 takes the one-core path (6.5 s, rc 0). VS_MAX_THREADS=2 hits (rc 0). VS_WORKERS=1 gets
  rc 2: "VS_WORKERS (1) is gone: a run takes a thread a core; cap the threads with VS_MAX_THREADS=N (or --max-threads N)".
- Warm `bin/vs -e '(+ 1 2 3)'` after one miss: **CPU 15–25 ms (user+sys) per hit**, against 287 ms for the front's
  boot (`--version`), so every hit skipped the front. Wall time was 20–170 ms, because the box was at load 16–52 on 8
  cores (other lanes were compiling). The ~10 ms wall target (9–11 ms in the branch's own 05-after.txt at load 10.7)
  is **not re-shown here** at this load. A quiet-box re-time is owed.

## Suites on the native front at 25868c2d3e (suites.txt, main_test.txt, main_test-direct.txt)

The named Batch C suites, with VS_ENGINE unset: build_gen 26/0, build_starlark_fresh 23/0, cli 131/0, main_fs_move
10/0, main_fs_u64 9/0, main_project_paths 5/0, session 25/0, watcher 63/0. main_test walled in that run (compile hit the
600 s cap at load 133). Run alone with a 2400 s cap, it gave **275/4**. Those are the same 4 FAILs as the Batch C
baseline (R1's main_test-after-fixpass: alias-libs and the three default-libs, 1brc's G2), and main_test-direct.txt has
the FAIL lines. The vs-e-cache branch's own suites (07-suites) are being re-run by their owner, so they are **pending**.

## R6 checks on 44af1e1d90 (r6-checks.txt)

- check-build-gen-fresh: PASS x2, both halves.
- records (`bin/vs dist static toolchain/records.vs` then `check records`): definitions 18747 · stale 0 · doubled 0.
- check-examples (docs/examples/README.md: compile toolchain/check-examples.vs, then run it on vs-aot --host for docs/examples/hello,
  docs/examples/lib and docs/examples/caps), first run on a cold compile cache at load 30–70: hello 4/4 PASS. lib got 4/6 and caps got 3/13,
  and **every FAIL is one of the README's cold `vs compile` steps (build-proof.vs, caps main.vs) hitting the 180 s
  cap** (exit 124), plus the steps that need what those compiles would have written. That is the cold-cache cap that
  R6's WALKTHROUGH-3 already names as open for the fresh-machine gate. Next: warm those compiles with no cap, then
  re-run (r6-examples-warm.txt).

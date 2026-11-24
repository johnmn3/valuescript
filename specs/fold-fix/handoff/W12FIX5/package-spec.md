# W12 DEV-IMAGE DISCRIMINATOR — VENUE PACKAGE SPEC

Purpose: build the walk+apar **dev image** (redef link — nothing dropped) from the
W12 impl tree on a real box, reproduce the baseline, and run the cache
discriminator end-to-end. Self-contained: a venue agent (heron) or the operator
(Mac) can execute this with no further questions.

## The question

W12's fold cache (in core.vs: `prog-h-fold-cache` atom + `fold-cache-arm!` +
consult inside `prog-h-fold-slices`) measured **pass 0 / fail 2** in its
original session test on the dev image. Hypothesis (DEFECTS lane's proven
binding law): the session install replaces `prog-h-fold-cache` with a NEW atom
and `prog-h-fold-slices` with a new body, but the test's `(vs.core/fold …)`
reaches the image's `prog--fold--4`, whose call to `prog-h-fold-slices` is an
intra-core DIRECT binding — it runs the image's engine body, derefing the
image's atom (never armed). The installed `fold-cache-arm!` arms the session's
atom. No error anywhere; the cache is simply never consulted; exactly the two
cache-hit rows fail.

**Discriminator** (`probe.py`): direct calls to the installed
`prog-h-fold-slices` (expect bank + hit, cache-size grows) vs `(vs.core/fold …)`
(cache-size must stay 0 if the hypothesis holds).

**Pair 6 is NOT a usable vehicle** — proven 3×: its production core image
dropped `prog-h-in-ns` and the whole W12 surface (no core_vars roster row
reaches them), so every session-install route walls before the test loads. Do
not substitute the pair-6 tree or the pair-6 pair.

## 1. File set

### A. `impl-tests/` — clean copy, 396 MB total

From `~/workspace/1brc-pickup/impl-tests/` on hatch. Must include:

| Piece                        | Why                                                                                                                                                                                                                                                                                                                                  |
| ---------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `vs/` (290 MB)               | The source tree the dev image is built FROM (see identity, §2). Contains `src/vs/` sources, `toolchain/` (mint-records, records.py, byform-link), `term/hosts/c/` (embed source + build), `test/vs/` (session tests), `records/` (seed records), `src/vs/kernel/wasm/valuescript.wasm` (the builder), `node_modules/` (wabt 1.0.39). |
| `run-local.sh`               | The build driver: stages A (records copy) → B (mint) → C (linkstream) → D (redef link) → embed build → session phase. Stamp-resumable.                                                                                                                                                                                               |
| `session_tests.py`           | The session test driver (run-local's phase + step 4 below).                                                                                                                                                                                                                                                                          |
| `shim/` (`sitecustomize.py`) | PYTHONPATH shim run-local sets. A hatch write-fault workaround; harmless on a healthy box. Keep it.                                                                                                                                                                                                                                  |

EXCLUDE from the copy (stale hatch state, ~300 MB): `local-devimg/`,
`mint-work/`, `mint-work2/`, `records-mint/`, `*.log`, `__pycache__/`.

### B. Lane files — kilobytes

| File (hatch path)                             | Role                                                                                                                                                                     |
| --------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `lanes/W12FIX/probe.py`                       | The discriminator (step 3). Usage: `probe.py <embed> <img> <ses-dir> <vs-root>`; it extracts the `(declare …)` forms + W12 forms from `<vs-root>/src/vs/core.vs` itself. |
| `lanes/W12FIX2/impl_w12_cache_direct_test.vs` | The corrected session test (step 4): 3 arms (vector, range, wrong-answer guard) driving the installed `prog-h-fold-slices` directly.                                     |
| `lanes/W12FIX2/watch_and_probe.sh`            | REFERENCE ONLY — do not run it (its paths are absolute `/home/hatch/…` and its phase 0 relaunches run-local). Steps 3–4 below are its phases 2–3 transcribed.            |
| `lanes/W12FIX/impl_w12_cache_accept_test.vs`  | Optional passenger: the pair-level acceptance test, for the later pair witness. Not used by this package's run.                                                          |

## 2. The tree under test — identity (verify BEFORE building)

The dev image is built from **`impl-tests/vs`** — the composed impl tree
carrying the W12 cache code. Verify:

- `sha256sum impl-tests/vs/src/vs/core.vs` starts **`4cd60f90edbc1279`** and
  `grep -c fold-cache impl-tests/vs/src/vs/core.vs` = **10** (site 1 only:
  the atom, `fold-cache-arm!`, the consult inside `prog-h-fold-slices`).
  This file is byte-identical to `impl-build/repo/vs/src/vs/core.vs` on hatch.
- NOT the pair-6 tree: its core.vs hashes `c4d01aa73de7…` with 13 fold-cache
  hits (fermi's second consult site). If your copy shows that hash, you have
  the wrong tree — stop.
- Builder: `sha256sum impl-tests/vs/src/vs/kernel/wasm/valuescript.wasm`
  starts **`fff078ba7b1509d4`** (pair 6's builder — the mint's compiler).
- Seed records present: `impl-tests/vs/records/` — 18 entries, ~130 MB
  (stage A copies them as the mint base).
- The mint set is exactly 5 files from this tree:
  `src/vs/macros.vs`, `src/vs/analyzer.vs`, `src/vs/core.vs`,
  `src/vs/jit_wasm.vs`, `src/vs/wasm/backend.vs`. **`core_vars.vs` is never
  minted** — it is not in the set and must stay out.
- Session-phase test files present in-tree: `vs/test/vs/impl_w12_cache_test.vs`
  (the ORIGINAL test — the baseline), `impl_pb_seed_test.vs`,
  `impl_door_test.vs`, `impl_apar_test.vs`.

## 3. Layout on the venue

`run-local.sh` derives all paths from `$HOME/workspace/1brc-pickup/impl-tests`
— unpack the package so that:

- `impl-tests/` lands at `$HOME/workspace/1brc-pickup/impl-tests/`
- lane files land at `$HOME/workspace/1brc-pickup/lanes/W12FIX/probe.py` and
  `$HOME/workspace/1brc-pickup/lanes/W12FIX2/impl_w12_cache_direct_test.vs`

With that layout, no file needs editing. (If the layout is impossible, edit
the `V=`/`B=` lines at the top of run-local.sh and pass matching paths in
steps 3–4 — every other path is an argument.)

## 4. Toolchain requirements

- **wasmtime 45.0.1** on PATH. run-local.sh prepends `/home/hatch/.local/bin`
  (a harmless no-op elsewhere) — ensure 45.0.1 is reachable by whatever local
  means. Mint sessions invoke it as:
  `wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864`.
- **wabt**: the tree's own `node_modules/wabt` (1.0.39) must come FIRST on
  PATH ahead of any system wabt 1.0.36 — current WAT sources use `try_table`,
  which 1.0.36 rejects (TOOLS.md rule).
- **node**: v24 (hatch runs v24.22.1; heron has v22.23.4 and v24.4.1 — prefer
  v24).
- **python3** (3.12.3 on hatch): mint-records, records.py, session_tests.py
  and probe.py are all python3.
- **cc** (gcc or clang) for the embed build, plus the **wasmtime 45.0.1 C
  API**: `vs/term/hosts/c/build` self-downloads the prebuilt c-api tarball
  (sha256 `641417c7b86324e3dd986cebd33da68e88963f2b7707a86551c366f178086d79`)
  into `~/.cache/vs-hosts/` — needs `curl` + network once, or pre-seed
  `$WASMTIME_C_API` with an extracted c-api dir containing
  `lib/libwasmtime.a` + `include/`.
  **MAC CAVEAT:** the build script's default tarball is
  `wasmtime-v45.0.1-x86_64-linux-c-api`. On macOS, pre-seed `WASMTIME_C_API`
  with the extracted **aarch64-macos** c-api build of wasmtime 45.0.1
  (`wasmtime-v45.0.1-aarch64-macos-c-api`) — the script checks
  `$WASMTIME_C_API/lib/libwasmtime.a` first and skips its download if present.
- **Disk:** ≥10 GB free (package 396 MB; stage A copies the 130 MB records,
  stage B writes thousands of mint windows, stages C–D write stream + link
  products).
- **Load gate:** do not start stage B while load1 > 8. The mint runs
  `--jobs 2`.

## 5. Commands, in order

```bash
PKG=$HOME/workspace/1brc-pickup
V=$PKG/impl-tests/vs
W=$PKG/impl-tests/local-devimg

# 1. Identity checks (must all pass before building)
sha256sum $V/src/vs/core.vs                      # expect 4cd60f90edbc1279…
grep -c fold-cache $V/src/vs/core.vs             # expect 10
sha256sum $V/src/vs/kernel/wasm/valuescript.wasm # expect fff078ba7b1509d4…

# 2. Build the dev image + baseline session phase (the long pole).
#    Stamp-resumable: if the process dies, relaunch the identical command —
#    stamped stages are skipped and mint windows persist (a stage-B restart
#    re-runs the current file's serial session; windows don't skip within
#    a session). Run exactly ONE instance at a time.
nohup $PKG/impl-tests/run-local.sh > $PKG/run-local.out 2>&1 &
#    Done when the process exits and run-local.out ends with
#    "== SESSION PHASE RC=…". The session phase runs the ORIGINAL
#    impl_w12_cache_test.vs on the dev image — expected baseline:
#    pass 0 / fail 2 (that reproduction is itself a receipt).
#    Record the image identity it prints ("== dev image: sha256 …").

IMG=$W/link/byform.wasm
EMBED=$V/term/hosts/c/vs-embed

# 3. The discriminator (watch_and_probe.sh phase 2, transcribed).
#    The session dir MUST exist before the embed runs.
mkdir -p $PKG/lanes/W12FIX2/ses_probe
timeout 3600 python3 $PKG/lanes/W12FIX/probe.py \
  "$EMBED" "$IMG" $PKG/lanes/W12FIX2/ses_probe "$V" \
  > $PKG/lanes/W12FIX2/probe_dev.log 2>&1

# 4. The corrected direct test (watch_and_probe.sh phase 3, transcribed).
mkdir -p $PKG/lanes/W12FIX2/ses_direct
timeout 3600 python3 $PKG/impl-tests/session_tests.py \
  "$EMBED" "$IMG" $PKG/lanes/W12FIX2/ses_direct "$V" \
  $PKG/lanes/W12FIX2/impl_w12_cache_direct_test.vs \
  > $PKG/lanes/W12FIX2/direct_test.log 2>&1
```

## 6. Expected outputs and how to read the verdict

- **`probe_dev.log`** — one line per probe: arm-state; direct-engine-1/-2 with
  cache-size after each; assoc-bank / get-miss / slice-key micro-probes;
  fold-vector-armed and fold-range-armed with cache-size after each; disarm.
  - **Verdict TEST-VEHICLE-WRONG (hypothesis holds)** iff BOTH: the direct
    calls bank and hit (cache-size grows after the direct calls; the second
    direct call adds 0 slice-fn invocations) AND the `(fold …)` arms leave
    cache-size at 0.
  - Any other pattern = hypothesis fails. Do not improvise a fix — send the
    log back verbatim; the mechanism gets named from it.
- **`direct_test.log`** — session_tests summary for the direct test. Under the
  hypothesis: **all 3 arms PASS** (vector, range, wrong-answer guard).
- **`run-local.out`** — stage lines A–D, the dev-image sha256 line, and the
  session-phase results incl. the baseline `impl_w12_cache_test.vs` 0/2
  reproduction.

## 7. Receipts — where they go

Push these four artifacts to branch **`claude/upbeat-fermi-4xc6x4`** under
**`specs/fold-fix/w12-devimg/`** (git blobs/trees API — the campaign's verified
route; plain git https credentials are broken on hatch):

- `probe_dev.log`, `direct_test.log`, `run-local.out`, and the dev image's
  sha256 (as printed in run-local.out; do not push the image itself).

Venue variants: on **heron**, post a RESULT in `lane-m/heron-mailbox` naming
the push commit (or carrying the two logs inline if the push route fails). On
the **Mac** (operator-run), paste `probe_dev.log` + `direct_test.log` back
into the chat.

## 8. Time budget and pitfalls

- Stage B (mint) is the long pole: 5 files serial, core.vs alone ~2,970
  windows. On hatch under fleet contention it did not finish in 3 h; on a
  quiet 4-core / 15 GB box budget **1–3 h** for stage B, minutes for stage C,
  ≤50 min worst case for the stage-D link (3000 s timeout is in-script),
  minutes for embed + session phase, and ≤1 h caps (their timeouts) on each
  of steps 3–4. Total worst case: half a day.
- Session dirs must pre-exist (steps 3–4 `mkdir -p`) — the embed fails
  against a missing session dir.
- Never run two run-local instances against the same work dir — concurrent
  mints corrupt each other's windows.
- A warm `~/.cache/vs/compile` silently voids compile _timing_ measurements;
  this run is correctness-only, so it does not matter here — but move the
  cache aside if anyone quotes times from these logs.

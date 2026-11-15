#!/usr/bin/env bash
# VS adapter conformance: compile the memstat bench driver with the
# WORKTREE's own toolchain (the opcost.vs recipe: node vs/bin/vs from
# the repo root) and run it under wasmtime. Evidence lands in
# evidence/conformance-vs.txt. Outputs stay in this adapter dir
# (build/), never /tmp.
#
# Vehicle finding (2026-10-25, this lane): the same driver compiled by
# the box's installed `vs` (which anchors to a different checkout,
# ~/src/atom.broker-land38) produces a program that RUN-TRIPs at
# vs.core/rt-class-block-size form 1 — the kernel receipt functions are
# unreachable in that vehicle's pair. Compiled by the worktree
# toolchain against this tree's records, the identical source runs
# clean. The adapter therefore standardizes on the worktree vehicle;
# the installed-vs failure is a vehicle defect, not a tree defect.
set -u
cd "$(dirname "$0")"
mkdir -p build evidence
REPO="$(cd ../../../../.. && pwd)"
export PATH="$REPO/node_modules/.bin:$HOME/.local/bin:/home/hatch/.local/bin:$PATH"
rm -f build/memstat_driver.wasm
if ! (cd "$REPO" && node vs/bin/vs compile vs/bench/membench/adapters/vs/memstat_driver.vs \
      -o vs/bench/membench/adapters/vs/build/memstat_driver.wasm) > build/compile.txt 2>&1; then
  echo "COMPILE FAILED — see build/compile.txt:" >&2
  tail -15 build/compile.txt >&2
  exit 1
fi
{
  echo "vs adapter conformance — $(date -Is) — box: $(hostname)"
  echo "vehicle: worktree node vs/bin/vs (repo $REPO) — wasmtime: $(wasmtime --version)"
  tail -2 build/compile.txt
  echo "compiled"
  wasmtime run -W threads=y -W shared-memory=y -W exceptions=y \
    -W max-wasm-stack=67108864 --dir .::/ build/memstat_driver.wasm 2>&1
  echo "run-exit=$?"
} | tee evidence/conformance-vs.txt
grep -q "VS_ADAPTER_VERDICT=PASS" evidence/conformance-vs.txt

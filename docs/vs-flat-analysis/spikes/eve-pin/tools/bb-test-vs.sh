#!/usr/bin/env bash
# bb-test-vs.sh <eve-tree> <label> — eve's own ValueScript seat (`bb test:vs`, eve's bb.edn) run in a COPY of <eve-tree>
# (so the tree itself gains no target/), with THIS ValueScript's bin first on PATH and VS_EVE_ROOT naming the copy (the
# launcher appends its own eve roots after the task's VS_CLJ_ROOTS: unset, they would be the tree beside vs/).
set -uo pipefail
VS="${VS_TREE:-/home/user/valuescript}"
src="$1"; label="$2"
S="/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/eve-pin/bbvs-$label-$(date +%s)"
mkdir -p "$S" || exit 1
cp -r "$src" "$S/eve" || exit 1
rm -rf "$S/eve/.git"   # a worktree's .git pointer file: the copy is a plain tree
cd "$S/eve" || exit 1
export PATH="$VS/bin:$PATH"
echo "BB-TEST-VS label=$label source=$src ($(git -C "$src" rev-parse --short HEAD)) copy=$S/eve vs=$(command -v vs) ($(git -C "$VS" rev-parse --short HEAD)) bb=$(bb --version) wasmtime=$(wasmtime --version)"
t0=$(date +%s)
VS_EVE_ROOT="$S/eve" timeout "${BB_TIMEOUT:-2400}" bb test:vs; rc=$?
t1=$(date +%s)
echo "BB-TEST-VS rc=$rc wall=$((t1-t0))s wasm=$( [ -f target/vs/vs_main.wasm ] && wc -c < target/vs/vs_main.wasm || echo none )"

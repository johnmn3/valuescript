#!/usr/bin/env bash
# tl-12b eval-parity-wired — a single test entrypoint must wire the
# eval-parity leg: `vs/test/eval-parity/run --check` reports `diff=0 -> PASS`
# (exit 0) as part of the standard invocation.
#
# Measured 2026-10-11: no wiring exists — eval-parity is a separate script,
# human-remembered. FAILS (missing capability).
set -u
# shellcheck disable=SC1091
. "$(dirname "$0")/lib.sh"

id="tl-12b"
hit=""
# wiring means invocation, not a comment mention: `vs test` accepts an
# eval-parity flag, or vs-wasm-leg's test path calls test/eval-parity/run.
if "$VS_BIN" test --help 2>&1 | grep -qi 'eval-parity\|evalparity'; then hit="vs test --help mentions eval-parity"; fi
if [ -z "$hit" ] && grep -q 'eval-parity/run' "$VS_DIR/scripts/vs-wasm-leg" 2>/dev/null; then
  hit="vs-wasm-leg invokes test/eval-parity/run"
fi
if [ -n "$hit" ]; then
  tl_result "$id" PASS "eval-parity wired: $hit"
else
  tl_result "$id" FAIL "no eval-parity leg in the standard suite invocation (separate script, human-remembered)"
fi

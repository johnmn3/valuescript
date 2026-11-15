#!/usr/bin/env bash
# tl-12a up1-smoke-wired — a single test entrypoint must wire the UP1 smoke
# leg: invoking the entrypoint's UP1-smoke leg runs the 23-row --smoke as
# part of the standard suite invocation.
#
# Measured 2026-10-11: no wiring exists — the UP1 harness
# (test/up1-conformance/run) is a separate script, run per-work by hand;
# `vs test` knows nothing of it. FAILS (missing capability).
set -u
# shellcheck disable=SC1091
. "$(dirname "$0")/lib.sh"

id="tl-12a"
# the wiring: `vs test` (or the ledger runner) accepts a flag/verb that runs
# the UP1 smoke, e.g. `vs test --up1-smoke`, or test-ledger/run documents it
hit=""
# wiring means invocation, not a comment mention: `vs test` accepts a UP1
# flag, or vs-wasm-leg's test path calls test/up1-conformance/run.
if "$VS_BIN" test --help 2>&1 | grep -qi 'up1'; then hit="vs test --help mentions up1"; fi
if [ -z "$hit" ] && grep -q 'up1-conformance/run' "$VS_DIR/scripts/vs-wasm-leg" 2>/dev/null; then
  hit="vs-wasm-leg invokes test/up1-conformance/run"
fi
if [ -n "$hit" ]; then
  tl_result "$id" PASS "UP1 smoke wired: $hit"
else
  tl_result "$id" FAIL "no UP1-smoke leg in the standard suite invocation (separate script, human-remembered)"
fi

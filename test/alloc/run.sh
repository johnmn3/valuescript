#!/usr/bin/env bash
# vs/test/alloc/run.sh — allocator subsystem correctness / conformance / static tests.
# Each test prints TAP-ish "ok/not ok" lines and exits 0/1. Summary:
#   ALLOC-TEST: <passed> passed, <failed> failed -> PASS|FAIL
# Exit 0 only when every test passes. (On current code the gap tests FAIL by
# design — they assert the VSv1 end state; see README.md.)
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
export PATH="/home/john/.local/bin:$PATH"
pass=0; failed=0
run() { # run <label> <command...>
  local label="$1"; shift
  echo "== $label =="
  if "$@" > /tmp/alloc-test-out.txt 2>&1; then
    pass=$((pass+1)); echo "--> PASS"
  else
    failed=$((failed+1)); echo "--> FAIL"
  fi
  sed 's/^/    /' /tmp/alloc-test-out.txt
}
run "ALLOC-C1 foreign-free-queued-not-bitmap-cleared" node "$HERE/test-c1-foreign-free.mjs"
run "ALLOC-C2 live-path-stamps-owner-zero"           node "$HERE/test-c2-owner-zero.mjs"
run "ALLOC-M1 return-queue"                          node "$HERE/test-m1-rq.mjs"
run "ALLOC-M2 orphan-adoption"                       node "$HERE/test-m2-orphan.mjs"
run "static structural checks"                       bash "$HERE/static-checks.sh"

echo "ALLOC-TEST: $pass passed, $failed failed -> $([ "$failed" -eq 0 ] && echo PASS || echo FAIL)"
[ "$failed" -eq 0 ]

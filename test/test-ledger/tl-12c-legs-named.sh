#!/usr/bin/env bash
# tl-12c legs-named (L16 C12) — `vs test` with no pattern ends with the UP1 smoke leg and the eval-parity leg, each a
# named verdict in the summary line; a failing leg makes the run exit 1; a run with a pattern has no legs. Hermetic: a
# 2-file suite in a scratch directory (VS_TEST_DIR), the legs stubbed (VS_TEST_UP1_CMD / VS_TEST_EVAL_PARITY_CMD) so
# what is asserted is the wiring — the real legs' own verdicts are tl-05a (UP1) and vs/test/eval-parity/run.
set -u
# shellcheck disable=SC1091
. "$(dirname "$0")/lib.sh"

id="tl-12c"
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
tl_stub_suite "$t/suite"
export VS_TEST_DIR="$t/suite" VS_TEST_TIMEOUT=40 VS_TEST_LEGS=1 VS_TEST_UP1_CMD=true VS_TEST_EVAL_PARITY_CMD=true
bad() { tl_result "$id" FAIL "$*"; exit 0; }

out="$("$VS_BIN" test 2>&1)"; rc=$?
[ "$rc" = 0 ] && printf '%s' "$out" | grep -q '^VS-TEST: files=2 pass=2 fail=0 walled=0 up1-smoke=PASS eval-parity=PASS$' \
  || bad "no-pattern run: rc $rc, summary [$(printf '%s' "$out" | tail -1)]"
out="$(VS_TEST_UP1_CMD=false "$VS_BIN" test 2>&1)"; rc=$?
[ "$rc" = 1 ] && printf '%s' "$out" | grep -q '^VS-TEST: files=2 pass=2 fail=0 walled=0 up1-smoke=FAIL eval-parity=PASS$' \
  || bad "a failing UP1 leg: rc $rc, summary [$(printf '%s' "$out" | tail -1)]"
out="$("$VS_BIN" test a_test 2>&1)"; rc=$?
[ "$rc" = 0 ] && printf '%s' "$out" | grep -q '^VS-TEST: files=1 pass=1 fail=0 walled=0$' \
  || bad "a pattern run: rc $rc, summary [$(printf '%s' "$out" | tail -1)] (a pattern run has no legs)"
# over another suite (VS_TEST_DIR set) with VS_TEST_LEGS unset there are NO legs: a stubbed-failing leg is never run, the summary has none
# (the audit's must-fix 2: toolchain/test's documented `VS_TEST_DIR=... vs test` must not end in the UP1 smoke)
out="$(env -u VS_TEST_LEGS VS_TEST_UP1_CMD=false VS_TEST_EVAL_PARITY_CMD=false "$VS_BIN" test 2>&1)"; rc=$?
[ "$rc" = 0 ] && printf '%s' "$out" | grep -q '^VS-TEST: files=2 pass=2 fail=0 walled=0$' \
  || bad "a VS_TEST_DIR suite ran the legs: rc $rc, summary [$(printf '%s' "$out" | tail -1)]"
# the default legs are the real harnesses: the commands the launcher composes exist in the tree
for p in test/up1-conformance/run vs/test/eval-parity/run; do
  [ -f "$REPO_ROOT/$p" ] || bad "the leg's harness is absent: $p"
done
tl_result "$id" PASS "no-pattern run: up1-smoke=PASS eval-parity=PASS in the summary; a failing leg -> rc 1 and =FAIL; a pattern run and a VS_TEST_DIR suite (VS_TEST_LEGS unset) have no legs"

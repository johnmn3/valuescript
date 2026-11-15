#!/usr/bin/env bash
# tl-05a up1-receipt-drift — the UP1 red set must be EXACTLY the pinned set:
# no new reds, no red→green flips without a ledger update, no green→red
# regressions. Any unrecorded change FAILS.
#
# Fast path: --smoke (23 rows, ~25 s) with --check-receipt against the
# pinned full board; the runner only compares the selected rows, so a smoke
# run never false-positives on unselected rows. The authoritative check is
# the full --all run (TL_05A_FULL=1, ~25 min on 4 cores).
#
# Close-aware (2026-10-11, Phase 2): rows in
# test/up1-conformance/receipts/UP1-CLOSE-LOG.md are expected to differ
# (they were closed per UP1-CLOSE-PROCEDURE.md). A diff set consisting
# ONLY of closed rows PASSES with a note; any other diff FAILS.
set -u
# shellcheck disable=SC1091
. "$(dirname "$0")/lib.sh"

id="tl-05a"
receipt="$REPO_ROOT/test/up1-conformance/receipts/finish-11a577fe.tsv"
close_log="$REPO_ROOT/test/up1-conformance/receipts/UP1-CLOSE-LOG.md"
[ -f "$receipt" ] || tl_die "$id" "pinned receipt missing: $receipt"

mode="--smoke"
if [ "${TL_05A_FULL:-0}" = "1" ]; then mode="--all"; fi

out="$(nice -n 10 "$REPO_ROOT/test/up1-conformance/run" "$mode" \
  --check-receipt "$receipt" --out "/tmp/test-ledger-out/tl-05a" 2>&1)"
rc=$?
if [ "$rc" = "0" ]; then
  tl_result "$id" PASS "$mode: every selected verdict matches $receipt"
  exit 0
fi
# The check differed. If every differing row is in the close log, the drift
# is a recorded close, not unrecorded drift.
diffs="$(printf '%s' "$out" | grep -o '^  c[0-9]*' | tr -d ' ' || true)"
if [ -z "$diffs" ]; then
  tl_result "$id" FAIL "$mode: verdicts differ from receipt (rc=$rc) but no row ids parsed"
  exit 0
fi
unclosed=""
for d in $diffs; do
  if [ -f "$close_log" ] && grep -q "^- $d " "$close_log"; then
    : # closed per the ledger
  else
    unclosed="$unclosed $d"
  fi
done
if [ -z "$unclosed" ]; then
  tl_result "$id" PASS "$mode: diffs are only ledger-closed rows ($diffs)"
else
  first="$(printf '%s' "$out" | grep -m3 '^  c[0-9]' | tr '\n' '; ')"
  tl_result "$id" FAIL "$mode: unrecorded verdict drift:$unclosed (first: $first)"
fi

#!/usr/bin/env bash
# tl-05c up1-red-class-spotchecks — one pinned row per verdict class is
# re-run standalone via the UP1 runner; each must reproduce its pinned
# verdict AND its pinned reason (the failure is the known bug, not a new
# one wearing the same verdict).
#
# Detail keys are stable substrings of the pinned detail (wasm fn numbers
# like fn1329 shift between runs and are NOT pinned).
set -u
# shellcheck disable=SC1091
. "$(dirname "$0")/lib.sh"

id="tl-05c"
# id|pinned-verdict|stable detail key
cases="c0175|fail-value|[nil ()] vs [{:tag nil
c0307|fail-threw|#threw #error { vs [true true \"vfld\"]
c0174|compile-trip|macroexpand: Unable to resolve symbol: resolve in this context
c6312|run-trap|host.method-call-1"

fails=0
while IFS='|' read -r case_id want_verdict want_key; do
  [ -n "$case_id" ] || continue
  outdir="/tmp/test-ledger-out/tl-05c/$case_id"
  mkdir -p "$outdir"
  if ! nice -n 10 "$REPO_ROOT/test/up1-conformance/run" --ids "$case_id" \
      --out "$outdir" >"$outdir.driver.log" 2>&1; then
    echo "  $case_id: runner failed (see $outdir.driver.log)" >&2
    fails=$((fails + 1)); continue
  fi
  got="$(awk -F'\t' -v id="$case_id" '$1==id {print $2 "\t" $3}' "$outdir/results.tsv")"
  got_verdict="${got%%$'\t'*}"; got_detail="${got#*$'\t'}"
  if [ "$got_verdict" != "$want_verdict" ]; then
    echo "  $case_id: verdict drift — pinned $want_verdict, now $got_verdict" >&2
    fails=$((fails + 1)); continue
  fi
  if ! printf '%s' "$got_detail" | grep -qF "$want_key"; then
    echo "  $case_id: verdict $got_verdict matches but detail lost its pinned key:" >&2
    echo "    pinned key: $want_key" >&2
    echo "    now: $(printf '%s' "$got_detail" | head -c 160)" >&2
    fails=$((fails + 1)); continue
  fi
  echo "  $case_id: $got_verdict, pinned reason reproduced"
done <<< "$cases"

if [ "$fails" = "0" ]; then
  tl_result "$id" PASS "4/4 rows reproduce pinned verdict + reason"
else
  tl_result "$id" FAIL "$fails/4 rows drifted (see above)"
fi

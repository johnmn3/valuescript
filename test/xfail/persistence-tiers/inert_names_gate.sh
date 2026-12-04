#!/usr/bin/env bash
# inert_names_gate.sh — L14 C13 (G13): the V.init-era tier names do not resolve on the builder under test.
#   usage: inert_names_gate.sh [vs]      (default: vs/bin/vs; VALUESCRIPT_PATH selects the builder)
# Each probe form is compiled and run. A name that is gone trips at run time naming ITSELF
# (MEASURED 2026-10-13: `vs -e "(vs.core/no-such-fn-xyz 1)"` -> `RUN-TRIP form 0 vs.core/no-such-fn-xyz`, rc 1).
# PASS: that trip.  FAIL: the form ran (the name still exists), or failed some other way (e.g. `RUN-TRIP form 0 js/V.init`).
VS="${1:-$(cd "$(dirname "$0")/../../.." && pwd)/bin/vs}"
fail=0
probe() {   # name form
  local out rc
  out="$(timeout 80 "$VS" -e "$2" 2>&1)"; rc=$?
  if [ $rc -ne 0 ] && printf '%s' "$out" | grep -qF "RUN-TRIP form 0 $1"; then
    echo "PASS $1: does not resolve"
  else
    echo "FAIL $1: rc=$rc, $(printf '%s' "$out" | head -c 160 | tr '\n' ' ')"; fail=1
  fi
}
probe "vs.core/flush-to-mmap" "(vs.core/flush-to-mmap)"
probe "vs.core/init" "(vs.core/init {:useMmapTier true})"
probe "vs.core/set-drain-pending-page-sync" "(vs.core/set-drain-pending-page-sync (fn [] nil))"
echo "INERT-NAMES-GATE: $([ $fail = 0 ] && echo PASS || echo FAIL)"
exit $fail

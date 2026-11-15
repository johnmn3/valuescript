#!/usr/bin/env bash
# tl-11a conformance-dir-resolved — vs/test/conformance/ must either be gone
# or contain a README.md stating it is a placeholder, what superseded it
# (UP1's conformance corpus), and when it may be removed.
#
# Measured 2026-10-11: the directory exists, is empty, and is undocumented.
# FAILS (missing capability — the placeholder is unexplained).
set -u
# shellcheck disable=SC1091
. "$(dirname "$0")/lib.sh"

id="tl-11a"
dir="$VS_DIR/test/conformance"
if [ ! -d "$dir" ]; then
  tl_result "$id" PASS "vs/test/conformance/ is gone"
  exit 0
fi
if [ -f "$dir/README.md" ] \
   && grep -qi 'placeholder' "$dir/README.md" \
   && grep -qi 'up1' "$dir/README.md"; then
  tl_result "$id" PASS "vs/test/conformance/README.md documents the placeholder (superseded by UP1)"
else
  tl_result "$id" FAIL "vs/test/conformance/ exists but is empty and undocumented (no README naming it a placeholder / UP1 as successor)"
fi

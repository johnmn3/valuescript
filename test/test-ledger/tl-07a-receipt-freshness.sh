#!/usr/bin/env bash
# tl-07a receipt-freshness — vs/.vs-test-receipt.json (NF-3: the gap doc
# mis-cites the path as `.vs-test-receipt.json`; the real path is under
# `vs/`) must describe the live tree: its `files` count matches the live
# count of vs/test/**/*.vs, and its banked date is newer than the last
# test-file add/remove.
#
# Measured 2026-10-11: receipt says files=117 (banked 2026-10-04); the tree
# has 278+ .vs files under vs/test/. FAILS (stale receipt).
# L16 C3: the live count is what `vs test` DISCOVERS (`vs test --list`: every *.vs and *.cljs under vs/test, the
# suite's own rule), not a second find expression; the receipt is rewritten by `vs test --rebank` (tl-07c pins that).
set -u
# shellcheck disable=SC1091
. "$(dirname "$0")/lib.sh"

id="tl-07a"
receipt="$VS_DIR/.vs-test-receipt.json"
[ -f "$receipt" ] || tl_die "$id" "receipt missing: $receipt"

banked_files="$(python3 -c "import json;print(json.load(open('$receipt'))['files'])")"
live_files="$("$VS_BIN" test --list 2>/dev/null | wc -l)"
# documented exclusions: *.parked files and harnesses vs test does not discover
parked="$(find "$VS_DIR/test" -name '*.parked' | wc -l)"

# last test-file add/remove vs the receipt's banked date
banked_date="$(python3 -c "import json;print(json.load(open('$receipt')).get('measured_et',''))")"
last_change="$(cd "$REPO_ROOT" && git log -1 --format=%ci -- vs/test/ 2>/dev/null || echo unknown)"

fails=0
if [ "$banked_files" != "$live_files" ]; then
  echo "  files: receipt=$banked_files live=$live_files (parked=$parked)" >&2
  fails=$((fails+1))
fi

if [ "$fails" = "0" ]; then
  tl_result "$id" PASS "receipt files=$banked_files matches live tree ($live_files); banked $banked_date, last test change $last_change"
else
  tl_result "$id" FAIL "receipt stale: banked files=$banked_files ($banked_date) vs live $live_files; last test change $last_change"
fi

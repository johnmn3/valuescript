#!/usr/bin/env bash
# tl-04f mapping (L16 C8) — every one of the VSv1 auto_transducify deftests (32 at 1b37d45e) maps to a VSv2 deftest that exists:
# vs/scripts/check-tl04-mapping exits 0 when every row is OK or a PENDING row the xf* README ACCOUNTS for (red-first, named,
# with the reason and what turns it green); it exits 1 on a MISSING or UNACCOUNTED row. Its own self-test (two plants refused,
# an unaccounted plant refused, --strict refusing pending) runs first. L17's bar is `check-tl04-mapping --strict` (pending=0).
set -u
# shellcheck disable=SC1091
. "$(dirname "$0")/lib.sh"

id="tl-04f"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
bash "$VS_DIR/scripts/check-tl04-mapping" --self-test > "$tmp/self.out" 2>&1 || { tl_result "$id" FAIL "self-test: $(tail -2 "$tmp/self.out" | tr '\n' ' ')"; exit 0; }
bash "$VS_DIR/scripts/check-tl04-mapping" > "$tmp/map.out" 2>&1; rc=$?
last="$(tail -1 "$tmp/map.out")"
if [ "$rc" = 0 ]; then
  tl_result "$id" PASS "$last (pending rows named by the gate and accounted in the xf* README)"
else
  tl_result "$id" FAIL "rc=$rc: $last"
fi

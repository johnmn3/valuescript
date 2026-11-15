#!/usr/bin/env bash
# tl-07c rebank-behavior (L16 C3) — `vs test --rebank` rewrites the receipt from a full green run and refuses
# otherwise. Hermetic: a 2-file suite in a scratch directory (VS_TEST_DIR), a scratch receipt (VS_TEST_RECEIPT), the two
# legs stubbed (VS_TEST_UP1_CMD / VS_TEST_EVAL_PARITY_CMD) — the real receipt is never touched. Four runs:
#   1  green suite, both legs PASS      -> rc 0, receipt written: files=2 pass=2 fail=0 walled=0, legs PASS, 2 PASS rows
#   2  the same suite plus a failing file -> rc 1, the receipt byte-identical to run 1's
#   3  the green suite, a leg FAIL        -> rc 1, the receipt byte-identical to run 1's, the summary names the leg
#   4  --rebank with a pattern            -> rc 2, the receipt byte-identical to run 1's
# and the flag is documented: `vs test --help` and vs/docs/testing.md both name --rebank.
set -u
# shellcheck disable=SC1091
. "$(dirname "$0")/lib.sh"

id="tl-07c"
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
rcp="$t/receipt.json"
tl_stub_suite "$t/suite"
export VS_TEST_DIR="$t/suite" VS_TEST_RECEIPT="$rcp" VS_TEST_TIMEOUT=40 VS_TEST_LEGS=1 VS_TEST_UP1_CMD=true VS_TEST_EVAL_PARITY_CMD=true
bad() { tl_result "$id" FAIL "$*"; exit 0; }

grep -q -e '--rebank' "$VS_DIR/docs/testing.md" || bad "vs/docs/testing.md does not document --rebank"
"$VS_BIN" test --help 2>&1 | grep -q -e '--rebank' || bad "vs test --help does not name --rebank"

out1="$("$VS_BIN" test --jobs 2 --rebank 2>&1)"; rc1=$?
[ "$rc1" = 0 ] || bad "run 1 (green): rc $rc1: $(printf '%s' "$out1" | tail -3 | tr '\n' ' ')"
[ -f "$rcp" ] || bad "run 1 (green): no receipt written"
python3 -I - "$rcp" <<'PY' || bad "run 1: the receipt is not files=2 pass=2 fail=0 walled=0 with legs PASS and two PASS rows"
import json, sys
r = json.load(open(sys.argv[1]))
ok = (r["files"], r["pass"], r["fail"], r["walled"]) == (2, 2, 0, 0) \
    and r["legs"] == {"up1-smoke": "PASS", "eval-parity": "PASS"} \
    and len(r["rows"]) == 2 and all(x.startswith("PASS") for x in r["rows"]) \
    and r["artifact_sha256"] and "ET" in r["measured_et"]
sys.exit(0 if ok else 1)
PY
printf '%s' "$out1" | grep -q 'VS-TEST: files=2 pass=2 fail=0 walled=0 up1-smoke=PASS eval-parity=PASS' \
  || bad "run 1: the summary does not name both legs: $(printf '%s' "$out1" | tail -2 | tr '\n' ' ')"
cp "$rcp" "$t/receipt.run1"

tl_stub_suite "$t/suite" fail
out2="$("$VS_BIN" test --jobs 2 --rebank 2>&1)"; rc2=$?
[ "$rc2" = 1 ] || bad "run 2 (a failing file): rc $rc2, not 1"
cmp -s "$rcp" "$t/receipt.run1" || bad "run 2 (a failing file): the receipt changed"
rm -f "$t/suite/sub/c_test.vs"

out3="$(VS_TEST_EVAL_PARITY_CMD=false "$VS_BIN" test --rebank 2>&1)"; rc3=$?
[ "$rc3" = 1 ] || bad "run 3 (a leg FAIL): rc $rc3, not 1"
printf '%s' "$out3" | grep -q 'up1-smoke=PASS eval-parity=FAIL' || bad "run 3: the summary does not read eval-parity=FAIL: $(printf '%s' "$out3" | tail -3 | tr '\n' ' ')"
cmp -s "$rcp" "$t/receipt.run1" || bad "run 3 (a leg FAIL): the receipt changed"

"$VS_BIN" test --rebank a_test >/dev/null 2>&1; rc4=$?
[ "$rc4" = 2 ] || bad "run 4 (--rebank with a pattern): rc $rc4, not 2"
cmp -s "$rcp" "$t/receipt.run1" || bad "run 4: the receipt changed"
tl_result "$id" PASS "--rebank: green run banks (files=2, legs PASS); a failing file, a failing leg and a pattern each leave the receipt byte-identical (rc 1, 1, 2); documented in --help and testing.md"

#!/usr/bin/env bash
# tl-07b rebank-procedure-documented — the `vs test` command surface must
# offer a documented, single-command re-bank that regenerates
# vs/.vs-test-receipt.json from a full run, with the operator rule for when
# the bank may move (new baseline vs regression), and it must refuse to
# silently re-bank a red suite (re-bank requires fail=0 walled=0 or an
# explicit override flag).
#
# Measured 2026-10-11: no such command exists — `vs test --help` documents
# no re-bank verb, and no script regenerates the receipt. The reader
# verified "nothing re-banks it". FAILS (missing capability).
set -u
# shellcheck disable=SC1091
. "$(dirname "$0")/lib.sh"

id="tl-07b"
# a re-bank entry point: a vs verb/flag or a committed script whose name or
# help text says it regenerates the .vs-test-receipt.json
hit=""
if "$VS_BIN" test --help 2>&1 | grep -qi 'rebank\|re-bank'; then hit="vs test --help mentions re-bank"; fi
if [ -z "$hit" ]; then
  hit="$(grep -rli 'rebank\|re-bank' "$VS_DIR/scripts" 2>/dev/null | head -2 | tr '\n' ' ')"
fi
if [ -z "$hit" ]; then
  # the receipt writer may live next to the test runner under another name
  # (excluding this ledger's own scripts, whose names contain 'rebank')
  hit="$(find "$VS_DIR" -maxdepth 3 -iname '*rebank*' -not -path '*/.git/*' \
    -not -path "$TL_LEDGER_DIR/*" 2>/dev/null | head -2 | tr '\n' ' ')"
fi
if [ -n "$hit" ]; then
  tl_result "$id" PASS "re-bank entry point: $hit"
else
  tl_result "$id" FAIL "no documented single-command re-bank for vs/.vs-test-receipt.json (no vs verb/flag, no script)"
fi

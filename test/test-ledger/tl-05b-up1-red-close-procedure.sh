#!/usr/bin/env bash
# tl-05b up1-red-close-procedure — the red-row close workflow must be
# documented, mechanical, and auditable: fix lands → row re-run → receipt
# updated → still-red row removed with the fixing commit cited → close
# recorded in the ledger (row id → fixing commit → new verdict).
#
# Measured 2026-10-11: no documented procedure exists — the ledger goes stale
# by default. FAILS (missing workflow) until a UP1-LEDGER.md (or equivalent)
# documents the close procedure and the repo follows it.
set -u
# shellcheck disable=SC1091
. "$(dirname "$0")/lib.sh"

id="tl-05b"
# The procedure doc: any committed file whose name says it governs the UP1
# ledger / red-row close workflow.
doc="$(find "$REPO_ROOT" -maxdepth 3 \( -iname '*up1-ledger*' -o -iname '*red-close*' -o -iname '*ledger-currency*' \) \
  -not -path '*/.git/*' -not -path '*/out/*' -not -path "$TL_LEDGER_DIR/*" 2>/dev/null | head -3)"
if [ -z "$doc" ]; then
  # also accept the procedure living inside the UP1 dir docs
  doc="$(grep -rli 'red.*row.*close\|close.*procedure' "$REPO_ROOT/test/up1-conformance" \
    --include='*.md' 2>/dev/null | grep -vi 'finish-report' | head -3)"
fi
if [ -n "$doc" ]; then
  tl_result "$id" PASS "close procedure documented: $(printf '%s' "$doc" | tr '\n' ' ')"
else
  tl_result "$id" FAIL "no documented UP1 red-row close procedure (no *up1-ledger*/*red-close* doc; fix→rerun→receipt→ledger unaudited)"
fi

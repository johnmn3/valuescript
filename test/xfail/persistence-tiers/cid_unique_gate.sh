#!/usr/bin/env bash
# cid_unique_gate.sh — L14 C3 (G12): two boots of the shipped CLI mint different page CIDs for the same program.
#   usage: cid_unique_gate.sh [vs]      (default: vs/bin/vs; VALUESCRIPT_PATH selects the builder)
# Runs cid_unique_print.prog (kept as .prog so the suite's *.vs discovery does not count a program as a test; copied to a
# temporary .vs here) twice; PASS when both runs print a `PAGE-CID <32 hex>` line, neither CID is zero, and the two differ.
D="$(cd "$(dirname "$0")" && pwd)"
VS="${1:-$D/../../../bin/vs}"
T="$(mktemp -d)"; cp "$D/cid_unique_print.prog" "$T/cid_unique_print.vs"
a="$(cd /tmp && timeout 120 "$VS" "$T/cid_unique_print.vs" 2>&1 | grep -m1 '^PAGE-CID ')"
b="$(cd /tmp && timeout 120 "$VS" "$T/cid_unique_print.vs" 2>&1 | grep -m1 '^PAGE-CID ')"
echo "run 1: ${a:-<no PAGE-CID line>}"
echo "run 2: ${b:-<no PAGE-CID line>}"
z="PAGE-CID 00000000000000000000000000000000"
if [ -n "$a" ] && [ -n "$b" ] && [ "$a" != "$z" ] && [ "$b" != "$z" ] && [ "$a" != "$b" ]; then
  echo "CID-UNIQUE-GATE: PASS"; exit 0
fi
echo "CID-UNIQUE-GATE: FAIL"; exit 1

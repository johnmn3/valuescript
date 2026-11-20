#!/usr/bin/env python3
"""patch-land-gate.py — pair-build.sh's land stage takes a pair whose byform-land stopped at ITS SPEED GATE alone.

collate.sh's rule for a staged measurement pair (specs/jobs/collate.sh, the land leg: "rc is capture-not-fatal; the
pair-hash check below decides"): byform-land has written all nine files before the gate runs; the gate's line is
recorded ($P/land-speed-gate.txt) and reported, and the pair is installed in the STAGED tree for measurement. Any other
land failure stops as before. Apply only while the driver is not running (bash reads a script as it executes it)."""
p = '/home/user/build/scripts/pair-build.sh'; s = open(p).read()
old = """    step byform-land "$BYFORM_LEASH" bash -c 'cd "$1" && toolchain/byform-land "$2" "$3"' _ "$V" "$P/link" "$c"
"""
new = """    local lrc=0
    ( step byform-land "$BYFORM_LEASH" bash -c 'cd "$1" && toolchain/byform-land "$2" "$3"' _ "$V" "$P/link" "$c" ) || lrc=$?
    grep -aE 'SPEED-GATE: ' "$P/logs/byform-land.log" | tail -1 > "$P/land-speed-gate.txt"
    if [ $lrc != 0 ]; then
      # collate.sh's rule for a staged measurement pair: a land stopped by its speed gate ALONE wrote all nine files
      grep -aq "THE SPEED GATE rc=" "$P/logs/byform-land.log" || die "byform-land failed before its speed gate (rc=$lrc)"
      say "LAND STOPPED AT ITS SPEED GATE — recorded, pair taken for measurement in the staged tree: $(cat "$P/land-speed-gate.txt")"
    fi
"""
if new in s:
    print("already patched")
else:
    assert s.count(old) == 1
    open(p, 'w').write(s.replace(old, new)); print("patched")

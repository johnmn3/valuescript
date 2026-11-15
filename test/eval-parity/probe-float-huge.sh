#!/usr/bin/env bash
# vs/test/eval-parity/probe-float-huge.sh — `vs -e` prints a double past the long range as Clojure's Double.toString does.
#
# L12 round 6 (the 1e20 hand-off of L16 round 2). Measured on the committed builder before the fix (scratch lanes/L12r6/t/e20.log):
#   vs -e '1e20'   -> RUN-TRIP form 0 throw {:vs-type "java.lang.IllegalArgumentException", :message "Value out of range for long: 1.0E20"}
#   vs -e '1e19'   -> the same with 1.0E19;  vs -e '(println 1e20)' -> 1.0E20 (the READER and the program were never at fault)
# The cause is the printer (scripts/eval-render.vs): `(= v (long v))` called `long` on a double no long holds, and Clojure's
# `long` refuses it. The reader reads a float literal with an exponent as a Double whatever its integral value
# (semantics.md "numbers are Clojure's tower": a long that overflows throws, a double stays a double, an integer literal past
# the long range is a BigInt); the fix tests the i32 range before calling `long`.
# JVM Clojure 1.12.0 (scratch lanes/L12r6/jvm/fl.clj): 1e20 -> 1.0E20, 1.0e20 -> 1.0E20, -1e20 -> -1.0E20, 1e19 -> 1.0E19, 1e30 -> 1.0E30,
# 1e308 -> 1.0E308, 100000000000000000000.0 -> 1.0E20, 1e5 -> 100000.0. (An INTEGER literal past the long range is a BigInt, the tower's
# next rung; the printer's `str` of one omits the N a JVM `pr` prints — a printer arm this probe does not pin.)
#
#   probe-float-huge.sh        run each row with this tree's vs/bin/vs; prints one line per row, then
#                              `PROBE-FLOAT-HUGE: rows=<n> bad=<b> -> PASS|FAIL`; exit 0 only when bad = 0
# Needs wasmtime on PATH and Node (vs/bin/vs). ~16 s a row on a loaded 4-core box: run it in the background.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
VS="${VS:-$(cd "$HERE/../.." && pwd)/bin/vs}"
rows=0; bad=0
check() {  # check <source> <expected stdout line>
  local src="$1" want="$2" got
  rows=$((rows + 1))
  got="$("$VS" -e "$src" < /dev/null 2>&1 | head -3)"
  if [ "$got" = "$want" ]; then echo "ok   $src -> $got"; else bad=$((bad + 1)); echo "BAD  $src -> $got   (want $want)"; fi
}
check '1e20' '1.0E20'
check '1.0e20' '1.0E20'
check '-1e20' '-1.0E20'
check '1e19' '1.0E19'
check '1e30' '1.0E30'
check '100000000000000000000.0' '1.0E20'
check '1e5' '100000.0'
echo "PROBE-FLOAT-HUGE: rows=$rows bad=$bad -> $([ "$bad" = 0 ] && echo PASS || echo FAIL)"
[ "$bad" = 0 ]

#!/usr/bin/env bash
# fn.sh <dis-file> <function-name> [which=1] — print one function's disassembly (the <which>-th of that name), compacted:
# the address/bytes columns cut, the constant-folding noise of the block tests dropped.
dis="$1"; name="$2"; which="${3:-1}"
start=$(grep -n "^[0-9a-f]* func\[[0-9]*\] <$name>:" "$dis" | sed -n "${which}p" | cut -d: -f1)
[ -n "$start" ] || { echo "no function $name"; exit 1; }
end=$(awk -v s="$start" 'NR>s && /^[0-9a-f]+ func\[/ {print NR; exit}' "$dis")
sed -n "${start},$((end-1))p" "$dis" | cut -c30-150

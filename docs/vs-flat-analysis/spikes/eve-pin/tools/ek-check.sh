#!/usr/bin/env bash
# ek-check.sh <label> <eve-root> <set> — ONE `toolchain/eve-kernel --check --set <set>` against the eve tree <eve-root>.
# The work directory is <vs>/.work/eve-pin/ek-<label> (the script needs it under the VS tree's parent; .work/ is
# gitignored). Prints the verdict, the wall clock, and — for a set with a committed module — how the regenerated module
# differs from it, form by form (a module is one kernel form a line). Nothing is written in the tree (--check).
set -uo pipefail
VS="${VS_TREE:-/home/user/valuescript}"
label="$1"; eve="$2"; set_="$3"
work="$VS/.work/eve-pin/ek-$label"
mkdir -p "$work"
t0=$(date +%s)
out="$(cd "$VS" && EVE_KERNEL_WORK="$work" VS_EVE_ROOT="$eve" toolchain/eve-kernel --check --set "$set_" 2>&1)"; rc=$?
t1=$(date +%s)
echo "EK-CHECK label=$label eve=$(git -C "$eve" rev-parse --short HEAD 2>/dev/null) set=$set_ rc=$rc wall=$((t1-t0))s vs=$(git -C "$VS" rev-parse --short HEAD)"
printf '%s\n' "$out" | cut -c1-700 | head -80
mod="$(printf '%s\n' "$out" | sed -n 's/^EVE-KERNEL \(.*\) \(FRESH\|STALE\)$/\1/p' | head -1)"
regen="$work/regen-$set_.vs"
if [ -n "$mod" ] && [ -f "$regen" ]; then
  if [ -f "$VS/$mod" ]; then
    echo "EK-DIFF committed $mod: $(wc -l < "$VS/$mod") forms, $(wc -c < "$VS/$mod") B, sha256 $(sha256sum < "$VS/$mod" | cut -c1-16)"
    echo "EK-DIFF regenerated:        $(wc -l < "$regen") forms, $(wc -c < "$regen") B, sha256 $(sha256sum < "$regen" | cut -c1-16)"
    echo "EK-DIFF forms only in committed: $(diff <(cat "$VS/$mod") "$regen" | grep -c '^<')  forms only in regenerated: $(diff <(cat "$VS/$mod") "$regen" | grep -c '^>')"
  else
    echo "EK-DIFF no committed module at $mod (the set has never been written in this tree): regenerated $(wc -l < "$regen") forms, $(wc -c < "$regen") B, sha256 $(sha256sum < "$regen" | cut -c1-16)"
  fi
fi
for f in "$work/refused-$set_.log" "$work/pair-$set_/err.txt"; do
  [ -s "$f" ] && { echo "EK-FILE $f ($(wc -l < "$f") lines), first 12:"; head -12 "$f" | cut -c1-500; }
done
exit 0

#!/usr/bin/env bash
# equiv.sh <eve-tree> — the roots toolchain/eve-kernel computed BEFORE the VS_EVE_ROOT edit (adapters-only regex, launcher's
# eve root left at its default) and AFTER it (every root of the :vs row, VS_EVE_ROOT exported), and for each set's probe the
# prelude the launcher composes under each (its directory name is the checksum of its content). Read-only.
set -uo pipefail
VS=/home/user/valuescript
E="$1"
old_hr="$(sed -n '/^ *:vs  *\[/,/\]/p' "$E/hosts.edn" | grep -o '"adapters/[^"]*"' | tr -d '"' | sed "s|^|$E/|" | paste -sd:)"
new_hr="$(sed -n '/^ *:vs  *\[/,/\]/p' "$E/hosts.edn" | grep -o '"[^"]*"' | tr -d '"' | sed "s|^|$E/|" | paste -sd:)"
[ "$old_hr" = "$new_hr" ] && echo "ROOTS identical ($E): $(echo "$new_hr" | tr : '\n' | wc -l) roots" || { echo "ROOTS DIFFER ($E):"; diff <(echo "$old_hr" | tr : '\n') <(echo "$new_hr" | tr : '\n'); }
declare -A PROBE=(
  [shipped]="eve.hamt-util" [xxh3]="eve.net.u64 eve.net.xxh3"
  [codec]="eve.net.codec eve.net.bytes eve.net.u64 eve.net.xxh3 eve-kernel-test.lazy eve-kernel-test.numbers eve-kernel-test.preds eve-kernel-test.strings eve-kernel-test.arrays eve-kernel-test.colls eve-kernel-test.throwables"
  [coll]="eve.map eve.set" [atom]="eve.atom" [types]="eve-kernel-test.types")
declare -A EXTRA=([codec]="test-kernels/codec/cljc" [types]="test-kernels/types/cljc")
for set in shipped xxh3 codec coll atom types; do
  d="$PWD/p-$(basename "$E")-$set"; rm -rf "$d"; mkdir -p "$d"
  { printf '(ns eve-kernel.probe (:require'; for t in ${PROBE[$set]}; do printf ' [%s]' "$t"; done; printf '))\n'; } > "$d/probe.vs"
  x="${EXTRA[$set]:-}"
  o="$(cd "$d" && env -u VS_EVE_ROOT VS_CLJ_ROOTS="${x:+$VS/$x:}$old_hr:$E/src" bash "$VS/scripts/vs-wasm-leg" --print-argv compile probe.vs 2>&1 | grep -o 'vs1-prelude-[0-9]*' | head -1)"
  n="$(cd "$d" && env VS_EVE_ROOT="$E" VS_CLJ_ROOTS="${x:+$VS/$x:}$new_hr:$E/src" bash "$VS/scripts/vs-wasm-leg" --print-argv compile probe.vs 2>&1 | grep -o 'vs1-prelude-[0-9]*' | head -1)"
  if [ "$o" = "$n" ]; then r=SAME; else r=DIFFERENT; fi
  echo "set $set: before=$o after=$n -> $r"
  for pd in "$o" "$n"; do
    [ -f "/tmp/$pd/pre.map" ] && echo "   $pd: $(wc -l < /tmp/$pd/pre.map) pieces, $(wc -c < /tmp/$pd/pre.vs) B; from /home/user/eve/: $(grep -c '/home/user/eve/' /tmp/$pd/pre.map) ; from eve-0932-pin: $(grep -c 'eve-0932-pin' /tmp/$pd/pre.map)"
  done
done

#!/bin/bash
# run_u1probe.sh <probe.vs> <input.txt> <out.log> — run a gen_u1probe.py program over one input, every op: the program
# prints "OP i name" before op i, so a run that dies (a trap no try can catch) is restarted at i+1 and the death is
# recorded as "  DIED rc=<rc> <last stderr line>" under that op. The first run compiles the program (the mesh run cache
# keeps it); each restart is a cached run.
P=$1; IN=$2; OUT=$3
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH
VS=${VS_BIN:-/home/user/valuescript/bin/vs}
: > "$OUT"
s=0
for round in $(seq 1 200); do
  E=$(mktemp)
  timeout 900 $VS mesh "$P" --workers 1 -- "$IN" "$s" >> "$OUT" 2> "$E"
  rc=$?
  if tail -1 "$OUT" | grep -q '^DONE'; then rm -f "$E"; break; fi
  last=$(grep -a '^OP ' "$OUT" | tail -1 | cut -d' ' -f2)
  echo "  DIED rc=$rc $(grep -av '^\s*$' "$E" | tail -1 | cut -c1-300)" >> "$OUT"
  rm -f "$E"
  if [ -z "$last" ]; then echo "NO-OP-STARTED rc=$rc" >> "$OUT"; break; fi
  s=$((last + 1))
done

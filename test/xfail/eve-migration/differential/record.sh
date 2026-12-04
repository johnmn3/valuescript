#!/bin/bash
# record.sh [label] — EM4 C5: compile record.vs with the installed vs, then run each row of the suite in its own process
# and collect the kernel's traces in fixtures/kernel-traces.edn (one EDN line a seed; a row whose run dies is a
# `;; DIED <row> <reason>` line, never a silent gap), with a header naming the builder and the time.
set -uo pipefail
D="$(cd "$(dirname "$0")" && pwd)"; W="$(mktemp -d)"
( cd "$W" && VS_CLJ_ROOTS="$D/src" vs compile "$D/record.vs" -o record.wasm > compile.log 2>&1 ) || { tail -5 "$W/compile.log"; exit 1; }
RUN=(wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 "$W/record.wasm")
mkdir -p "$D/fixtures"; OUT="$D/fixtures/kernel-traces.edn"
B="$(sha256sum "$(dirname "$(readlink -f "$(command -v vs)")")/../src/vs/kernel/wasm/valuescript.wasm" 2>/dev/null | cut -c1-16)"
echo ";; EM4 C5 kernel traces: builder valuescript.wasm sha256 ${B:-unknown}, $(TZ=America/New_York date '+%Y-%m-%d %H:%M ET'), ${1:-the installed builder}" > "$OUT"
"${RUN[@]}" 2>/dev/null | grep '^ROW ' | while read -r _ kind n dom seed; do
  line="$(timeout 600 "${RUN[@]}" "$kind" "$n" "$dom" "$seed" 2> "$W/err" | grep '^{')"
  if [ -n "$line" ]; then echo "$line" >> "$OUT"
  else echo ";; DIED $kind $n $dom $seed: $(grep -v '^ *[0-9]*:\|^ *at \|^$' "$W/err" | head -2 | tr '\n' ' ')" >> "$OUT"; fi
done
echo "kernel traces: $(grep -c '^{' "$OUT") seeds, $(grep -c '^;; DIED' "$OUT") died -> $OUT"
rm -rf "$W"

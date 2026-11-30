#!/usr/bin/env bash
# ref.sh [ID-REGEX] [SIZES] — the reference hashes: every probe run unchanged on JVM Clojure (clojure CLI, shim/
# stands in for vs.core's alloc tracking and vs.net's sockets) at each size; writes refs.tsv (id, size, n, hash,
# engine, date ET). Data files are generated, used and deleted.
set -uo pipefail
MUSEUM_DIR="$(cd "$(dirname "$0")" && pwd)"
. "$MUSEUM_DIR/lib/harness.sh"
re="${1:-.}"
sizes="${2:-s m}"
refs="$MUSEUM_DIR/refs.tsv"
[ -f "$refs" ] || printf '# id\tsize\tn\thash\tengine\tdate\n' > "$refs"
while IFS=$'\t' read -r id cat file mode input ns nm lanes; do
  for sz in $sizes; do
    n=$ns; [ "$sz" = m ] && n=$nm
    read -r rc hash allocs units nsec <<< "$(exec_probe jvm "$id" "$mode" "$file" "$input" "$n" 1)"
    if [ "$rc" = 0 ]; then
      awk -F'\t' -v id="$id" -v sz="$sz" '!($1 == id && $2 == sz)' "$refs" > "$refs.tmp" && mv "$refs.tmp" "$refs"
      printf '%s\t%s\t%s\t%s\tjvm-clojure\t%s\n' "$id" "$sz" "$n" "$hash" "$(ts)" >> "$refs"
    fi
    log "REF $id $sz n=$n rc=$rc hash=$hash"
  done
done < <(manifest_rows "$re")
find "$MUSEUM_DATA" -maxdepth 1 -name '*.txt' -delete

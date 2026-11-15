#!/bin/bash
# replay.sh <jvm|bb> [eve|host|both] — EM4 C5: replay.clj on eve's JVM or babashka host (classpath: eve/src, the host's
# hosts.edn roots, differential/src) against fixtures/kernel-traces.edn.
set -euo pipefail
D="$(cd "$(dirname "$0")" && pwd)"; E="$(git -C "$D" rev-parse --show-toplevel)/eve"
H="${1:-jvm}"; WHICH="${2:-both}"
ROOTS="$(cd "$E" && bb -e "(require (quote [clojure.edn :as e])) (println (clojure.string/join \":\" (map #(str \"$E/\" %) (cons \"src\" (:$H (e/read-string (slurp \"hosts.edn\")))))))")"
case "$H" in
  jvm) P="\"$D/src\""; IFS=: read -ra RS <<< "$ROOTS"; for r in "${RS[@]}"; do P="$P \"$r\""; done
       (cd "$E" && clojure -Sdeps "{:paths [$P]}" -M "$D/replay.clj" "$D/fixtures/kernel-traces.edn" "$WHICH") ;;
  bb)  (cd "$E" && bb -cp "$D/src:$ROOTS" "$D/replay.clj" "$D/fixtures/kernel-traces.edn" "$WHICH") ;;
  *) echo "replay.sh: host jvm or bb" >&2; exit 2 ;;
esac

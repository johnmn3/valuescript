#!/usr/bin/env bash
# P1 driver (Lane E2): run p1.clj against the tip bodies.cljc and
# against the pre-refactor bodies.cljc (overlay first on classpath),
# byte-compare the call-leg lines. Fresh domain per run; a missing
# DONE line is failure, never rc=0 alone.
set -u
W="${1:-$HOME/e2-p1}"
REPO="$W/repo"
COHOST="$W/cohost"
TIMEOUT_S=300

python3 - "$REPO/eve" "$COHOST" "$REPO" "$W" <<'PYEOF'
import json, os, sys
eve, cohost, repo, w = sys.argv[1:5]
roots = ["src","adapters/slab-io/protocol/src","adapters/http/java/src",
"adapters/http-server/jdk/src","adapters/crypto/java/src",
"adapters/core/clojure/src","adapters/completion/clojure/src",
"adapters/coll/jvm/src","adapters/slab/heap/src",
"adapters/region/jvm-varhandle/src","adapters/encoding/java/src",
"adapters/int32/jvm/src","adapters/codec/byte-array/src",
"adapters/process/java/src","adapters/thread/jvm/src",
"adapters/types/jvm/src","adapters/types/js/src",
"adapters/journal-file/java/src"]
paths = [eve+"/"+r for r in roots] + [cohost+"/src", repo+"/multi-bodied/src"]
dep = "\n :deps {org.clojure/clojure {:mvn/version \"1.12.0\"}}}\n"
for name, ps in (("new", paths), ("old", [w+"/preref"]+paths)):
    os.makedirs(w+"/"+name, exist_ok=True)
    edn = "{:paths [" + " ".join(json.dumps(p) for p in ps) + "]" + dep
    open(w+"/"+name+"/deps.edn","w").write(edn)
print("deps written")
PYEOF

run() { # $1=mode
  rm -rf "$W/domain-$1"
  (cd "$W/$1" && MB_DIR="$W/domain-$1" timeout "$TIMEOUT_S" clojure -M "$W/p1.clj" "$1" > "$W/out-$1.txt" 2> "$W/out-$1.txt.err")
  echo "run $1 rc=$?"
}
run new
run old

echo "=== NEW ==="; cat "$W/out-new.txt"
echo "=== OLD (call legs) ==="; cat "$W/out-old.txt"
grep -E '^(CALL-|ERR-CALL|TIMEOUT-CALL)' "$W/out-new.txt" > "$W/call-new.txt" || true
grep -E '^(CALL-|ERR-CALL|TIMEOUT-CALL)' "$W/out-old.txt" > "$W/call-old.txt" || true
if diff -u "$W/call-old.txt" "$W/call-new.txt"; then echo "CALL-LEGS IDENTICAL"; else echo "CALL-LEGS DIFFER"; fi
grep -q "BODIES-API DONE" "$W/out-new.txt" && echo "P1-NEW-DONE OK" || { echo "P1-NEW-DONE MISSING"; tail -5 "$W/out-new.txt.err"; }
grep -q "BODIES-API OLD DONE" "$W/out-old.txt" && echo "P1-OLD-DONE OK" || { echo "P1-OLD-DONE MISSING"; tail -5 "$W/out-old.txt.err"; }

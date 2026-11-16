#!/usr/bin/env bash
# Phase-0 two-body gate runner (IMPL-PLAN §4a step 2): a JVM body
# and a basilisp body, each through its own seat's file-domain
# hosting, over ONE fresh shared domain directory, concurrently.
#   basilisp body: probe/lpy_body.lpy serve  (the mailbox slot :peer;
#                  evaluates the caller's forms with basilisp's eval)
#   JVM body:      probe/call.clj            (the caller, slot :jvm)
#   then, after both close: a JVM reader and a basilisp reader.
# PASS = CALL1 42; CALL2 {:doubled 42, :from-peer 6}; final VALUE at
# step 2 with both tags on both bodies and both readers; seals equal
# across all four prints; SHA-256 digests equal across all four.
#
# Usage: bash multi-bodied/probe/run-two-body.sh <workdir> <cohost-dir> <basilisp-bin>
# Needs: clojure CLI + JDK on PATH; basilisp 0.5.1.
set -u
WORK="$(mkdir -p "$1" && cd "$1" && pwd)"
COHOST="$(cd "$2" && pwd)"
BAS="$3"
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
EVE="$REPO/eve"
cd "$WORK"

python3 - "$EVE" "$COHOST" "$REPO" <<'PYEOF'
import json, sys
eve, cohost, repo = sys.argv[1:4]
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
edn = "{:paths [" + " ".join(json.dumps(p) for p in paths) + "]\n :deps {org.clojure/clojure {:mvn/version \"1.12.0\"}}}\n"
open("deps.edn","w").write(edn)
PYEOF

LPY_ARGS=""
for r in src adapters/slab-io/protocol/src adapters/http/python/src adapters/crypto/python/src adapters/core/clojure/src adapters/completion/basilisp/src adapters/coll/basilisp/src adapters/slab/heap/src adapters/region/ctypes/src adapters/encoding/python/src adapters/int32/portable/src adapters/codec/byte-array/src adapters/process/python/src adapters/thread/python/src adapters/types/basilisp/src adapters/journal-file/python/src; do
  LPY_ARGS="$LPY_ARGS -p $EVE/$r"
done
LPY_ARGS="$LPY_ARGS -p $COHOST/src -p $REPO/multi-bodied/src -p $REPO/multi-bodied"
lpy() { (cd "$EVE" && PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 timeout 1500 "$BAS" run $LPY_ARGS -n probe.lpy-body "$@"); }

export MB_DIR="$WORK/domain"
rm -rf "$MB_DIR"
echo "== run: basilisp serves, JVM calls =="
lpy serve peer jvm > lpy.out 2> lpy.err &
LPY=$!
# the basilisp body loads for minutes; the JVM caller starts on its READY line
for i in $(seq 1 280); do
  grep -q "LPY READY" lpy.out 2>/dev/null && break
  kill -0 $LPY 2>/dev/null || break
  sleep 5
done
grep -q "LPY READY" lpy.out || { echo "LPY-NEVER-READY"; tail -30 lpy.err; exit 3; }
timeout 420 clojure -M "$REPO/multi-bodied/probe/call.clj" > call.out 2> call.err
CALL_EXIT=$?
wait $LPY; LPY_EXIT=$?
timeout 420 clojure -M "$REPO/multi-bodied/probe/read.clj" > read.out 2> read.err
READ_EXIT=$?
lpy read > lpyread.out 2> lpyread.err
LPYREAD_EXIT=$?
{
  echo "CALL_EXIT=$CALL_EXIT LPY_EXIT=$LPY_EXIT READ_EXIT=$READ_EXIT LPYREAD_EXIT=$LPYREAD_EXIT"
  for f in lpy call read lpyread; do echo "--- $f.out ---"; cat $f.out; done
  for f in lpy call read lpyread; do echo "--- $f.err (tail) ---"; grep -v "JAVA_TOOL_OPTIONS\|^WARNING: Use of :paths" $f.err | tail -8; done
} > two-body-out.txt
cat two-body-out.txt

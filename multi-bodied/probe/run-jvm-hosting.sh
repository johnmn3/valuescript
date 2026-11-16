#!/usr/bin/env bash
# Phase-0 hosting probe runner (lane-m/multi-bodied-cohost).
# Stages: this branch's clone (the caller provides it as CWD's repo),
# a cohost.cljc clone at main, and a combined deps.edn; then runs
# serve.clj and call.clj CONCURRENTLY over one fresh domain dir and
# read.clj after both close. Verdict lines land in probe-out.txt.
#
# Usage:  bash multi-bodied/probe/run-jvm-hosting.sh [workdir]
# Needs:  git, a JDK on PATH (java), clojure CLI (installed here if
#         missing), network for Maven Central (org.clojure/clojure
#         1.12.0 + spec/core.specs) or a pre-seeded ~/.m2.
set -u
WORK="${1:-/tmp/mb-venue-run}"
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
EVE="$REPO/eve"
mkdir -p "$WORK"
cd "$WORK"

echo "== stage =="
java -version 2>&1 | head -1 || { echo "NO-JAVA"; exit 3; }
if ! command -v clojure >/dev/null 2>&1; then
  echo "installing clojure CLI"
  curl -sL -O https://github.com/clojure/brew-install/releases/latest/download/linux-install.sh \
    && bash linux-install.sh --prefix "$WORK/clj" >/dev/null 2>&1
  export PATH="$WORK/clj/bin:$PATH"
fi
command -v clojure >/dev/null 2>&1 || { echo "NO-CLOJURE"; exit 3; }
if [ ! -d cohost ]; then
  git clone --depth 1 https://github.com/johnmn3/cohost.cljc cohost 2>&1 | tail -1
fi
ls cohost/src/cohost/atom.cljc >/dev/null || { echo "NO-COHOST"; exit 3; }

python3 - "$EVE" "$WORK/cohost" "$REPO" <<'PYEOF'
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
# EDN, not JSON: a JSON object's ":" separators are invalid EDN tokens
# (measured 2026-11-09: "Error reading edn. Invalid token: :").
edn = "{:paths [" + " ".join(json.dumps(p) for p in paths) + "]\n :deps {org.clojure/clojure {:mvn/version \"1.12.0\"}}}\n"
open("deps.edn","w").write(edn)
print("deps.edn:", len(paths), "paths")
PYEOF

export MB_DIR="$WORK/domain"
rm -rf "$MB_DIR"
echo "== run (serve + call concurrent, then read) =="
timeout 420 clojure -M "$REPO/multi-bodied/probe/serve.clj" > serve.out 2> serve.err &
SRV=$!
sleep 5
timeout 420 clojure -M "$REPO/multi-bodied/probe/call.clj" > call.out 2> call.err
CALL_EXIT=$?
wait $SRV; SRV_EXIT=$?
timeout 420 clojure -M "$REPO/multi-bodied/probe/read.clj" > read.out 2> read.err
READ_EXIT=$?

{
  echo "CALL_EXIT=$CALL_EXIT SERVE_EXIT=$SRV_EXIT READ_EXIT=$READ_EXIT"
  echo "--- serve.out ---"; cat serve.out
  echo "--- call.out ---"; cat call.out
  echo "--- read.out ---"; cat read.out
  echo "--- serve.err (tail) ---"; tail -5 serve.err
  echo "--- call.err (tail) ---"; tail -5 call.err
  echo "--- read.err (tail) ---"; tail -5 read.err
} > probe-out.txt
cat probe-out.txt
# The lane reads the verdict from probe-out.txt: PASS requires
# CALL1= 42, CALL2 with :doubled 42, three equal DIGESTS-FINAL /
# PEER DIGESTS / READER DIGESTS, and VALUE step 2 with both tags.

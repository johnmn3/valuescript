#!/usr/bin/env bash
# Route 2 three-body Phase-0 run (lane-m/multi-bodied-cohost).
# Three bodies, concurrently as processes, over ONE shared Eve
# domain dir:
#   :ldk  native JVM body — stock Clojure 1.12.4 on OpenLDK
#         (ordinary OS process; Eve :clj seat unmodified)
#   :jvm  reference JVM body — stock Clojure CLI on the box JDK
#   :lpy  basilisk body — basilisp 0.5.1 (bank-10 venv)
# Program: multi-bodied/probe/route2/body.clj (both JVM bodies)
# and probe/route2/lpy_main.lpy (:lpy). Gate (verdict in
# probe-out.txt): all three VALUE lines equal with :step 3 and
# :by {:ldk 100 :jvm 42 :lpy 7}; :ldk and :jvm DIGESTS equal
# (seal + sha256); :lpy SEAL equal to theirs; CALL lines 42 /
# {:from-lpy 42} / 42; :lpy DIGEST either equal or printed
# BLOCKED F-MB-LPY-ROOTDIGEST.
#
# This is the buildout lane's variant (run-route2-aot.sh): the native body is plain
# `openldk` with the seat AOT-compiled; run-route2.sh is the Route 2 seat's variant
# (OpenLDK's warm Clojure image). Kept as two files so neither overwrites the other.
# Usage: bash run-route2-aot.sh [workdir]
# Env:   REPO (atom.broker worktree; default ~/workspace/multi-bodied-cohost)
#        LDK_HOME (openldk build dir; default ~/workspace/mb-route2/openldk)
#        JDK25 (default ~/workspace/mb-route2/tools/jdk-25.0.5+8)
#        COHOST_SRC (default ~/workspace/mb-route2/cohost/src)
#        LPY_VENV (default ~/workspace/mb-lpy-seat-run2/venv)
set -u
WORK="${1:-$HOME/workspace/mb-route2/run1}"
REPO="${REPO:-$HOME/workspace/multi-bodied-cohost}"
EVE="$REPO/eve"
LDK_HOME="${LDK_HOME:-$HOME/workspace/mb-route2/openldk}"
JDK25="${JDK25:-$HOME/workspace/mb-route2/tools/jdk-25.0.5+8}"
COHOST_SRC="${COHOST_SRC:-$HOME/workspace/mb-route2/cohost/src}"
LPY_VENV="${LPY_VENV:-$HOME/workspace/mb-lpy-seat-run2/venv}"
LANE_SRC="$REPO/multi-bodied/src"
PROBE_DIR="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$WORK"
export MB_DIR="$WORK/domain"
rm -rf "$MB_DIR" "$MB_DIR".*
OUT="$WORK/probe-out.txt"
: > "$OUT"
say() { echo "$@" | tee -a "$OUT"; }

# --- JVM-family classpath roots (run-jvm-hosting.sh's set) ---
JVM_ROOTS="src adapters/slab-io/protocol/src adapters/http/java/src adapters/http-server/jdk/src adapters/crypto/java/src adapters/core/clojure/src adapters/completion/clojure/src adapters/coll/jvm/src adapters/slab/heap/src adapters/region/jvm-varhandle/src adapters/encoding/java/src adapters/int32/jvm/src adapters/codec/byte-array/src adapters/process/java/src adapters/thread/jvm/src adapters/types/jvm/src adapters/types/js/src adapters/journal-file/java/src"
CP_PATHS=()
for r in $JVM_ROOTS; do CP_PATHS+=("$EVE/$r"); done
CP_PATHS+=("$COHOST_SRC" "$LANE_SRC")

# reference body: clojure CLI deps.edn
python3 - "$WORK" "${CP_PATHS[@]}" <<'PYEOF'
import json, sys
work, paths = sys.argv[1], sys.argv[2:]
# EDN, not JSON (the Clojure CLI rejects JSON: "Invalid token: :")
edn = "{:paths [" + " ".join(json.dumps(p) for p in paths) + "]\n :deps {org.clojure/clojure {:mvn/version \"1.12.0\"}}}\n"
open(work + "/deps.edn", "w").write(edn)
print("deps.edn:", len(paths), "paths")
PYEOF

# native body: plain classpath string
CP="$(IFS=:; echo "${CP_PATHS[*]}")"
# Clojure jars for the native body: CLOJURE_JARS (a ':'-joined list) when
# given, else OpenLDK's own lib/clojure set.
CLOJURE_JARS="${CLOJURE_JARS:-$LDK_HOME/lib/clojure/clojure-1.12.4.jar:$LDK_HOME/lib/clojure/spec.alpha-0.5.238.jar:$LDK_HOME/lib/clojure/core.specs.alpha-0.4.74.jar}"
# The native body loads the seat AOT-COMPILED (same sources, compiled by
# the JDK 25 javac-side Clojure compiler into $WORK/aot and put first on
# its classpath). Loaded from source, OpenLDK loses protocol interfaces
# between top-level forms: it clears SoftReferences at every GC and
# Clojure's DynamicClassLoader finds an earlier form's class only
# through a SoftReference cache (reduction: reductions/repro2.clj;
# measured failure: ClassNotFoundException eve.mem.ISyncableRegion).
rm -rf "$WORK/aot"; mkdir -p "$WORK/aot"
(cd "$WORK" && env -u JAVA_TOOL_OPTIONS "$JDK25/bin/java" -cp "aot:$CLOJURE_JARS:$CP" clojure.main -e "(binding [*compile-path* \"aot\"] (compile 'cohost.atom-eve-file) (compile 'cohost.atom) (compile 'cohost.bodies))" > aot.log 2>&1)
say "aot classes: $(find "$WORK/aot" -name '*.class' | wc -l)"
LDK_CP="$WORK/aot:$CLOJURE_JARS:$CP"

# basilisk roots (:lpy adapter set, run-lpy-probe.sh's list)
LPY_ROOTS="src adapters/slab-io/protocol/src adapters/http/python/src adapters/crypto/python/src adapters/core/clojure/src adapters/completion/basilisp/src adapters/coll/basilisp/src adapters/slab/heap/src adapters/region/ctypes/src adapters/encoding/python/src adapters/int32/portable/src adapters/codec/byte-array/src adapters/process/python/src adapters/thread/python/src adapters/types/basilisp/src adapters/journal-file/python/src"
LPY_ARGS=()
for r in $LPY_ROOTS; do LPY_ARGS+=(-p "$EVE/$r"); done
LPY_ARGS+=(-p "$COHOST_SRC" -p "$LANE_SRC" -p "$PROBE_DIR/../..")

say "== stage =="
say "work=$WORK repo=$REPO"
"$JDK25/bin/java" -version 2>&1 | head -1 | tee -a "$OUT"
java -version 2>&1 | head -1 | tee -a "$OUT"
"$LDK_HOME/openldk" -version 2>&1 | head -2 | tee -a "$OUT"
"$LPY_VENV/bin/basilisp" version 2>&1 | tee -a "$OUT"

say "== run: three bodies, concurrent =="
(cd "$WORK" && env -u JAVA_TOOL_OPTIONS JAVA_HOME="$JDK25" MB_BODY=ldk timeout 3300 "$LDK_HOME/openldk" -cp "$LDK_CP" clojure.main "$PROBE_DIR/body.clj" > ldk.out 2> ldk.err) &
LDK_PID=$!
(cd "$WORK" && CLJ_CONFIG="$HOME/workspace/eve-env/cljconfig" MB_BODY=jvm timeout 3300 clojure -M "$PROBE_DIR/body.clj" > jvm.out 2> jvm.err) &
JVM_PID=$!
(cd "$EVE" && PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 MB_BODY=lpy timeout 3300 "$LPY_VENV/bin/basilisp" run "${LPY_ARGS[@]}" -n probe.route2.lpy-main > "$WORK/lpy.out" 2> "$WORK/lpy.err") &
LPY_PID=$!
wait $LDK_PID; LDK_EXIT=$?
wait $JVM_PID; JVM_EXIT=$?
wait $LPY_PID; LPY_EXIT=$?
say "EXITS ldk=$LDK_EXIT jvm=$JVM_EXIT lpy=$LPY_EXIT"
for b in ldk jvm lpy; do
  say "--- $b.out ---"; cat "$WORK/$b.out" | tee -a "$OUT"
  say "--- $b.err (tail) ---"; tail -5 "$WORK/$b.err" | tee -a "$OUT"
done

say "== verdict =="
python3 - "$WORK" <<'PYEOF' | tee -a "$OUT"
import re, sys
work = sys.argv[1]
def lines(b):
    try: return open(f"{work}/{b}.out").read().splitlines()
    except FileNotFoundError: return []
def grab(b, key):
    for l in lines(b):
        if f" {key}=" in f" {l}": return l.split(f"{key}=",1)[1].strip()
    return None
vals = {b: grab(b, "VALUE") for b in ("ldk","jvm","lpy")}
digs = {b: grab(b, "DIGESTS") for b in ("ldk","jvm")}
seal_lpy = grab("lpy", "SEAL")
calls = {b: grab(b, "CALL") for b in ("ldk","jvm","lpy")}
ok = True
def check(name, cond):
    global ok
    print(("PASS " if cond else "FAIL ") + name)
    ok = ok and cond
check("values-present", all(vals.values()))
# Bodies print the same map with keys in their own order (basilisp's
# differs), so values and seals are compared field by field, not as text.
def norm_value(t):
    if not t: return None
    step = re.search(r":step (\d+)", t); trail = re.search(r":trail (\[[^\]]*\])", t); by = re.search(r":by \{([^}]*)\}", t)
    if not (step and trail and by): return None
    return (step.group(1), trail.group(1), tuple(sorted(re.findall(r":([\w-]+) (-?\d+)", by.group(1)))))
def seal_fields(t):
    m = re.search(r":seal \{([^}]*)\}", t or "")
    body = m.group(1) if m else (t or "").strip("{} ")
    return tuple(sorted(re.findall(r":([\w-]+) (-?\d+)", body))) or None
check("values-equal", norm_value(vals["ldk"]) is not None and norm_value(vals["ldk"]) == norm_value(vals["jvm"]) == norm_value(vals["lpy"]))
check("value-shape", vals["ldk"] is not None and ":step 3" in vals["ldk"] and ":ldk 100" in vals["ldk"] and ":jvm 42" in vals["ldk"] and ":lpy 7" in vals["ldk"])
check("digests-ldk-jvm-equal", digs["ldk"] is not None and digs["ldk"] == digs["jvm"])
check("lpy-seal-eq-jvm-seal", seal_fields(seal_lpy) is not None and seal_fields(seal_lpy) == seal_fields(digs["jvm"]))
# the :lpy body's own SHA-256 (the hosting's value-level digest runs on
# :lpy: STATUS bank 14), compared with the JVM bodies'
dig_lpy = grab("lpy", "DIGESTS")
sha = lambda t: (re.search(r":sha256 (\[[^\]]*\])", t or "") or [None, None])[1]
check("lpy-sha256-eq-jvm-sha256", sha(dig_lpy) is not None and sha(dig_lpy) == sha(digs["jvm"]))
check("call-ldk-42", calls["ldk"] == "42")
check("call-jvm-from-lpy", calls["jvm"] == "{:from-lpy 42}")
check("call-lpy-42", calls["lpy"] == "42")
print("ROUTE2-GATE:", "PASS" if ok else "FAIL")
PYEOF
say "== done =="
cat "$OUT"

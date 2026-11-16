#!/usr/bin/env bash
# Outliner miniature (Lane U, ember #12): a Bridges.call-shaped dispatch switch (600 cases, casts
# into non-nullable locals) forced through WasmFunctionOutliner at a small budget, then V8-validated
# and run. Before the fix V8 rejected the caller: "uninitialized non-defaultable local: 3".
# usage: om.sh <work-dir>     (~5 s; stock TeaVM 0.14.1 + fix/ outliner + hook/ WasmGCTarget,
# which is stock 0.14.1 plus the fork's outlineOversized call)
set -euo pipefail
W=$1; HERE=$(cd "$(dirname "$0")" && pwd); TVM=$(cd "$HERE/../../.." && pwd)
M2=${M2:-$HOME/.m2/repository}
TV=$(ls $M2/org/teavm/*/0.14.1/*.jar | grep -v devserver | tr '\n' ':')
rm -rf "$W" && mkdir -p "$W"/{src/om,c,hook,out}
python3 - "$W/src/om/OM.java" "${OM_CASES:-600}" <<'PY'
import sys
cases=[]; bodies=[]
N=int(sys.argv[2]) if len(sys.argv) > 2 else 600
for k in range(N):
    m=k%4
    if m==0: bodies.append(f"  static Object b{k}(String x) {{ return x + {k}; }}"); cases.append(f"      case {k}: return b{k}((String) a[0]);")
    elif m==1: bodies.append(f"  static long b{k}(Object s, long x) {{ return x + {k} + s.hashCode(); }}"); cases.append(f"      case {k}: return (Object) b{k}(s, ((Number) a[0]).longValue());")
    elif m==2: bodies.append(f"  static void b{k}(StringBuilder sb, Object o) {{ sb.append(o).append({k}); }}"); cases.append(f"      case {k}: b{k}((StringBuilder) s, a[0]); return null;")
    else: bodies.append(f"  static Object b{k}(Object[] o) {{ return o.length + {k}; }}"); cases.append(f"      case {k}: return b{k}((Object[]) a[0]);")
src="package om;\npublic final class OM {\n"+"\n".join(bodies)+"\n  public static Object call(int i, Object s, Object[] a) throws Throwable {\n    switch (i) {\n"+"\n".join(cases)+"\n      default: throw new UnsupportedOperationException(\"no \" + i);\n    }\n  }\n  public static void main(String[] args) throws Throwable {\n    StringBuilder sb = new StringBuilder();\n    Object r = call(0, null, new Object[] {\"v\"}) + \",\" + call(1, \"k\", new Object[] {5L}) + \",\" + call(2, sb, new Object[] {\"q\"}) + \",\" + sb + \",\" + call(" + str(N - 1) + ", null, new Object[] {new Object[] {1, 2}});\n    System.out.println(\"OM \" + r);\n  }\n}\n"
open(sys.argv[1],'w').write(src)
PY
javac -nowarn -d "$W/hook" -cp "$TV" "$TVM/fix/org/teavm/backend/wasm/generate/WasmFunctionOutliner.java" "$HERE/hook/org/teavm/backend/wasm/WasmGCTarget.java"
javac -nowarn -d "$W/c" -cp "$TV" "$W/src/om/OM.java" "$TVM/driver/spike/Build.java"
(cd "$W/out" && unzip -o -q -j $M2/org/teavm/teavm-core/0.14.1/teavm-core-0.14.1.jar org/teavm/backend/wasm/wasm-gc-runtime.js)
java -Xlog:gc:file=$W/gc.log -Xmx${OM_HEAP:-2g} -Dteavm.wasm.outlineOversized=true -Dteavm.wasm.outlineOnly=OM::call ${OM_JOPTS:-} -Dteavm.wasm.outlineBudget=${OM_BUDGET:-6000} \
  -cp "$W/hook:$W/c:$TV" spike.Build om.OM "$W/out" true 2 > "$W/build.log" 2>&1 || { tail -20 "$W/build.log"; exit 3; }
grep -E "OUTLINER: (fn om|relaxed|outlined)|BUILD-MS" "$W/build.log"
V=$(node --experimental-wasm-exnref "$HERE/v8-validate.mjs" "$W/out"); echo "$V"
case "$V" in *V8-VALID*) ;; *) echo "OM-FAIL validation"; exit 4;; esac
R=$(cd "$W/out" && node --experimental-wasm-exnref "$HERE/../run.mjs" "$PWD/classes.wasm" "$PWD/wasm-gc-runtime.js" 2>&1 | grep '^OM ' || true); echo "$R"
N=${OM_CASES:-600}; [ "$R" = "OM v0,113,null,q2,$((N + 1))" ] && echo OM-PASS || { echo OM-FAIL run; exit 5; }
grep -o "[0-9]*M->[0-9]*M" "$W/gc.log" | sed "s/.*->//; s/M//" | sort -n | tail -1 | sed "s/^/OM-MAX-LIVE-AFTER-GC-MB /"

#!/bin/bash
# c3-cross-process.sh <work-dir> — L20 C3: type words across processes and runtimes, over eve's own on-disk domain files
# (L19's VS adapter). <work-dir> is <eve-on-vs>/setup.sh's tree; VALUESCRIPT_PATH picks the builder; vs-eve-host is
# vs/hosts/eve-mmap/build's. Process A (c3_a.vs: T1 T2 T3) creates the domain and writes [word · n] blocks; the JVM
# (c3_jvm.clj, eve's JVM path) checks each word is eve.deftype.registry's for the name; process B (c3_b.vs: T4 T3 T2
# T1, the opposite order) rebuilds each instance by its word and dispatches. Prints `C3 JVM PASS` and `C3 PASS` when held.
set -uo pipefail
W="$(cd "$1" && pwd)"; H="$(cd "$(dirname "$0")" && pwd)"; R="$(git -C "$H" rev-parse --show-toplevel)"
X="$R/vs/.work/eve-mmap/vs-eve-host"; [ -x "$X" ] || { echo "C3: no $X (vs/hosts/eve-mmap/build)"; exit 2; }
ROOTS="$(cd "$W/eve" && bb -e '(println (clojure.string/join ":" (map #(str (System/getProperty "user.dir") "/" %)
                                         (conj (:vs (clojure.edn/read-string (slurp "hosts.edn"))) "src"))))')"
export VS_CLJ_ROOTS="$ROOTS:$W/spikesrc"
D="$W/c3"; rm -rf "$D"; mkdir -p "$D/domain"; cp "$H"/c3_a.vs "$H"/c3_b.vs "$D/"
cd "$D"
for p in c3_a c3_b; do
  timeout 900 "$R/vs/bin/vs" compile "$p.vs" -o "$p.wasm" > "$p.compile.log" 2>&1 || { echo "C3: compile $p"; tail -3 "$p.compile.log"; exit 1; }
done
OFFS=$("$X" --eve-root "$D/domain" --env EVE_BASE="$D/domain/d" c3_a.wasm | tee a.log | awk '/^C3 A wrote/{print $4, $5, $6}')
cat a.log
[ -n "$OFFS" ] || { echo "C3 FAIL: A wrote nothing"; exit 1; }
# the JVM: eve's src + hosts.edn's :jvm roots, over C3_JVM_CP (Clojure 1.12's jars, colon-separated) or `clojure -Spath`
JROOTS="$(cd "$W/eve" && bb -e '(println (clojure.string/join ":" (map #(str (System/getProperty "user.dir") "/" %)
                                          (cons "src" (:jvm (clojure.edn/read-string (slurp "hosts.edn")))))))')"
JCP="${C3_JVM_CP:-$(cd "$W/eve" && clojure -Spath 2>/dev/null)}"
[ -n "$JCP" ] || { echo "C3 FAIL: no JVM classpath (set C3_JVM_CP to Clojure 1.12's jars)"; exit 1; }
(cd "$W/eve" && timeout 300 java -Dfile.encoding=UTF-8 -cp "$JROOTS:$JCP" clojure.main "$H/c3_jvm.clj" "$D/domain/d" $OFFS 2>&1 \
   | grep -v '^Picked up') | tee jvm.log
"$X" --eve-root "$D/domain" --env EVE_BASE="$D/domain/d" --env EVE_OFFS="$OFFS" c3_b.wasm | tee b.log
grep -q '^C3 JVM PASS' jvm.log || { echo "C3 FAIL: the JVM did not confirm the words (jvm.log)"; exit 1; }
grep -q '^C3 PASS' b.log || exit 1

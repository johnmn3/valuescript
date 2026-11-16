#!/usr/bin/env bash
# pin25: #63's stand-in. Every form of lateu.repl/open-forms (late/repl/src/lateu/repl.clj), in order, evaluated
#   (1) on the JVM (stock Clojure 1.12.0, as repl-proof's jvm-open leg) and
#   (2) IN-IMAGE through the late path, on an EVEFILL=1 miniature (build-mini.sh: lateu.census in the app as in the
#       repl image), one `evefill <form>` arg per form (in-ns u.o before each; *ns* resets per arg).
# A form passes when the image evaluates it, its printed value equals the JVM's, and (as open-proof judges) it equals
# the expected value where one is given. Prints OPEN-MINI <n>/<total> and OPEN-MINI PASS|FAIL.
# usage: open-forms.sh <evefill-mini-dir> [forms.edn]   (JDK 21 on PATH or /workspace/tools; node 22+ or NODEBIN)
#   forms.edn: a vector of ["form" expected] pairs whose first form is (ns X) (e.g. exc-forms.edn); default: open-forms.
#   Prints <TAG> <n>/<total> and <TAG> PASS|FAIL, TAG = OPEN-MINI (open-forms) or FORMS-MINI (a forms file); a JVM value
#   that is not the expected one is reported (JVM-WANT) and fails the form too.
set -u
D=$(cd "$1" && pwd); FORMS=${2:+$(cd "$(dirname "$2")" && pwd)/$(basename "$2")}; TAG=OPEN-MINI; [ -n "$FORMS" ] && TAG=FORMS-MINI; HERE=$(cd "$(dirname "$0")" && pwd); LATE=$(dirname "$HERE")
M2=${M2:-$HOME/.m2/repository}; CLJ=$M2/org/clojure/clojure/1.12.0/clojure-1.12.0.jar
SPEC=$M2/org/clojure/spec.alpha/0.5.238/spec.alpha-0.5.238.jar:$M2/org/clojure/core.specs.alpha/0.4.74/core.specs.alpha-0.4.74.jar
command -v java >/dev/null || export PATH=/workspace/tools/jdk-21.0.13+9/bin:$PATH
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
java -cp "$CLJ:$SPEC" clojure.main -e "
(let [r (java.io.PushbackReader. (clojure.java.io/reader \"$LATE/repl/src/lateu/repl.clj\"))
      f (binding [*read-eval* false] (loop [] (let [x (read r)] (if (and (seq? x) (= (second x) 'open-forms)) x (recur)))))
      v (if (seq \"$FORMS\") (read-string (slurp \"$FORMS\")) (last f))
      nsn (second (read-string (ffirst v)))]
  (binding [*ns* *ns*]
    (doseq [[i [s w]] (map-indexed vector v)]
      (spit \"$T/args\" (str (if (zero? i) s (str \"(in-ns (quote \" nsn \")) \" s)) (char 0)) :append true)
      (let [[val p] (try (let [x (eval (read-string s))] [x (pr-str x)]) (catch Throwable t [::threw (str \"JVM-THREW \" t)]))]
        (spit \"$T/want\" (str (inc i) (char 9) (if (or (nil? w) (= val w)) \"ok\" (pr-str w)) (char 9) p \"\n\") :append true)))))" \
  || { echo "OPEN-MINI FAIL (jvm leg)"; exit 2; }
mapfile -d '' A < "$T/args"
rm -rf "$T/snap"; (cd "$HERE" && EVE_SNAP="$T/snap" timeout 900 ${NODEBIN:-node} --experimental-wasm-exnref run.mjs "$D/out/classes.wasm" "$D/out/wasm-gc-runtime.js" evefill "${A[@]}") > "$T/img" 2>&1
echo "image rc=$?"; grep -A9 RuntimeError "$T/img" | sed 's/ (wasm.*//' | head -10
python3 - "$T/want" "$T/img" "$TAG" <<'PY'
import sys, re
tag = sys.argv[3]
rows = [l.rstrip('\n').split('\t', 2) for l in open(sys.argv[1])]
got = {}
for l in open(sys.argv[2], errors='replace'):
    m = re.match(r'ARG (\d+) (OK|FAIL) (.*)', l.rstrip('\n'))
    if m: got[int(m.group(1))] = (m.group(2), m.group(3))
ok = 0
for i, want, jvm in rows:
    st, v = got.get(int(i), ('MISSING', ''))
    if want != 'ok':
        print('JVM-WANT %s jvm=%s want=%s' % (i, jvm[:200], want[:200]))
    elif st == 'OK' and v == jvm and not jvm.startswith('JVM-THREW'):
        ok += 1
    else:
        print(tag + '-BAD %s %s image=%s | jvm=%s | want=%s' % (i, st, v[:300], jvm[:200], want[:120]))
print('%s %d/%d' % (tag, ok, len(rows)))
print(tag + ' ' + ('PASS' if ok == len(rows) else 'FAIL'))
PY

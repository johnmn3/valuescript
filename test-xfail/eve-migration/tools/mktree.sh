#!/bin/bash
# mktree.sh <work-dir> [ns ...] — EM4's measurement vehicle: a copy of this repo's eve/ in which VS can compile and run
# eve's types on this base, so the realization behind EM4's held walls (types/vs, eve.core over protocols, the codec)
# is measured meanwhile. Four changes to the copy, none of them shipped, each the workaround of a named wall:
#
#   1. JIT-12 (VS's letfn capture, vs/test-xfail/jit-backend/letfn_outer_capture_test.vs, red on main's builder;
#      L20's fix lands with EM0): every letfn in eve/src written as let + named fns — L19's eve-shared-code.patch,
#      generalized (ctx-alloc!'s three fns are in dependency order; the rest are one fn each).
#   2. F1 + F2 (analyzer.vs's reserved-name rule; the macro evaluator's macro-time atoms — HELD by EM4's dispatch):
#      eve's type macros expanded on a JVM whose eve.types is VS's (expand_types.clj), each macro form in the copy
#      replaced by its expansion.
#   3. F1 again: the defmacros named deftype / extend-type renamed in the copy (no expanded file calls them), so VS
#      compiles the namespaces that define them.
#   4. the reader's 19-digit ratio literal (../probes/ratio_literal_19_digits.vs: the builder's reader traps): the one
#      such literal in eve's tests, numeric_tags_test.cljc's -1/340282366920938463463374607431768211456 (an evaluated
#      doseq vector), written as its computed value, (/ -1 340282366920938463463374607431768211456N).
#
# A reading over this tree is tagged VEHICLE (and, as every reading of this half, PRE-BRANCH-A).
# Roots for vs compile: $W/eve/src plus hosts.edn's :vs row under $W/eve (mktree.sh prints them to $W/roots).
set -euo pipefail
W="$1"; shift
NS="${*:-eve.map eve.set eve.vec eve.list eve.sorted eve.atom}"
H="$(cd "$(dirname "$0")" && pwd)"; R="$(git -C "$H" rev-parse --show-toplevel)"
mkdir -p "$W"; rm -rf "$W/eve" "$W/jvm-types"
tar -C "$R" --exclude=eve/node_modules --exclude=eve/target --exclude=eve/build --exclude=eve/.cpcache -cf - eve | tar -C "$W" -xf -
E="$W/eve"

# 1. letfn -> let + named fns
python3 - "$E/src" <<'PY'
import re, sys, pathlib
for p in pathlib.Path(sys.argv[1]).rglob('*.cljc'):
    s = p.read_text()
    if '(letfn [' not in s: continue
    if p.name == 'alloc.cljc':
        for n in ('try-alloc', 'remap-jvm!', 'grow!'):
            s = s.replace('(letfn [(' + n + ' [', '(let [' + n + ' (fn ' + n + ' [', 1).replace('(' + n + ' [ci', n + ' (fn ' + n + ' [ci', 1)
    s = re.sub(r'\(letfn \[\(([^\s\[\]()]+) \[', lambda m: '(let [' + m.group(1) + ' (fn ' + m.group(1) + ' [', s)
    p.write_text(s)
PY

# 2. eve's type macros expanded on the JVM with VS's eve.types (types/vs as eve/types.clj) and eve.core over protocols
mkdir -p "$W/jvm-types/eve" "$W/jvm-types/vs"; cp "$E/adapters/types/vs/src/eve/types.vs" "$W/jvm-types/eve/types.clj"
echo '(ns vs.interop "the JVM half of the vehicle: types/vs requires VS'"'"'s vs.interop, which only VS has")' > "$W/jvm-types/vs/interop.clj"
JVM_ROOTS=(src adapters/slab-io/protocol/src adapters/http/java/src adapters/crypto/java/src adapters/core/clojure/src
           adapters/completion/clojure/src adapters/coll/protocols/src adapters/slab/heap/src adapters/region/jvm-varhandle/src
           adapters/encoding/java/src adapters/int32/jvm/src adapters/codec/byte-array/src adapters/process/java/src)
P="\"$W/jvm-types\""; for r in "${JVM_ROOTS[@]}"; do P="$P \"$E/$r\""; done
(cd "$E" && clojure -Sdeps "{:paths [$P] :deps {org.clojure/clojure {:mvn/version \"1.12.0\"}}}" -M "$H/expand_types.clj" "$E/src" $NS)

# 3. the defmacros named deftype / extend-type renamed
for f in "$E/src/eve/deftype.cljc" "$E/src/eve/deftype_proto/macros.cljc" "$E/src/eve/alpha.cljc"; do
  sed -i -E 's/^\(defmacro (deftype|extend-type)$/(defmacro \1--vehicle-masked/; s/^\(defmacro (deftype|extend-type) /(defmacro \1--vehicle-masked /' "$f"
done

# 4. the 19-digit ratio literal as its computed value
sed -i 's|-1/340282366920938463463374607431768211456\]|(/ -1 340282366920938463463374607431768211456N)]|' "$E/test/eve/numeric_tags_test.cljc"
grep -q '(/ -1 340282366920938463463374607431768211456N)' "$E/test/eve/numeric_tags_test.cljc"

(cd "$E" && bb -e '(require (quote [clojure.edn :as e])) (println (clojure.string/join ":" (map #(str (System/getProperty "user.dir") "/" %) (cons "src" (:vs (e/read-string (slurp "hosts.edn")))))))') > "$W/roots"
echo "vehicle tree at $E; roots in $W/roots"

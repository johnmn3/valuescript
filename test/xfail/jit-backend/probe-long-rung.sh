#!/usr/bin/env bash
# probe-long-rung.sh <builder.wasm> [<vs-dir>] — the unboxed long rung (L12 round 8, C4) as plain programs, no `try`, no host-typed let.
#
# jit_long_rung_test.vs is the contract (deftests). A deftest harness binds host values in lets (`let [[r n] ...]`, `is`, `thrown?`), and
# every such binding is a hold (`r.h` / `r.l`, vs/docs/abi.md "The binding-site holds"): a builder whose runtime has no such legs (the
# committed builder before a chain carrying L04 MF1, or a member link over it) links them as `LEG!r.h` trap stubs, and the harness
# traps before it asserts anything. This probe therefore runs the SAME shapes (every zero-argument defn of the test file) as one
# program whose frames bind nothing host-typed, each selected by the command line (`*command-line-args*`), and checks the same facts:
#   ok-group   every non-throwing shape prints Clojure's value (JVM Clojure 1.12.0 answers, the test file's expected values);
#   overflow   each throwing shape ends uncaught with java.lang.ArithmeticException "integer overflow" (the checked row the rung's slow
#              path calls by name; the JVM's text is "long overflow", the class matches);
#   alloc      P1-P6 at 200,000 iterations allocate under 1,000 slab blocks (vs.core/start-alloc-tracking / stop-alloc-tracking).
# Shapes that hold (a join of long and Double into a host-typed loop local; a closure capture) stay deftests: mix-acc-lng, edge-clo,
# edge-clo-dbl. The compile is validate-by-default (`vs compile`, rc 66 on an invalid module), so a rung module wasm-validate refuses is
# a BAD row. Every line is `ok <label>` or `BAD <label>: <what it printed>`; the last is `PROBE-LONG-RUNG: <n> checks, <bad> bad`; the
# exit code is 1 when any is bad. Run it in the background (a compile + ~15 runs, about 2-4 minutes a builder): rule 5.
#   from vs/:  bash test/xfail/jit-backend/probe-long-rung.sh                                    # the committed builder: RED (alloc rows)
#              bash test/xfail/jit-backend/probe-long-rung.sh <work>/link/all.wasm               # a member link of jit_wasm.vs / wasm/backend.vs / wasm/encode.vs
set -uo pipefail
export PATH=/opt/node24/bin:$PATH
VSDIR="${2:-$(cd "$(dirname "$0")/../../.." && pwd)}"
B="${1:-$VSDIR/src/vs/kernel/wasm/valuescript.wasm}"
T="$VSDIR/test/xfail/jit-backend/jit_long_rung_test.vs"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
WT=(wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/)
V=(wasm-validate --enable-threads --enable-exceptions --enable-multi-memory)
n=0; bad=0
ok()  { n=$((n + 1)); echo "ok   $1"; }
no()  { n=$((n + 1)); bad=$((bad + 1)); echo "BAD  $1: $2"; }

# the driver: the test file's zero-argument shapes (+ call-it / count-to, which take an argument) as public defns, selected by argv
python3 - "$T" "$W/drv.vs" <<'PY'
import re, sys
src = open(sys.argv[1]).read()
skip = {'blocks-allocated', 'mix-acc-lng', 'edge-clo', 'edge-clo-dbl'}
throwing = {'ov-mul', 'ov-add', 'ov-add-neg', 'ov-sub', 'ov-mul-min-neg1', 'ov-mul-neg1-min', 'ov-inc', 'ov-dec', 'ov-big-lit'}
forms = []
for m in re.finditer(r'^\(defn- (\S+) (\[[^\]]*\]).*?(?=^\(def|^;;|^\Z)', src, re.S | re.M):
    if m.group(1) not in skip:
        forms.append((m.group(1), m.group(2), m.group(0).replace('defn-', 'defn', 1).rstrip()))
out = ['(defn pick [] (first *command-line-args*))'] + [t for _, _, t in forms]
out += ['(def alloc-r (atom nil))',
        '(defn sum-allocs [rows] (reduce (fn [s row] (+ s (:allocs row))) 0 rows))',
        '(defn run-tracked [f] (vs.core/start-alloc-tracking) (reset! alloc-r (f)) (sum-allocs (vs.core/stop-alloc-tracking)))']
for nm, pr, _ in forms:
    if pr != '[]': continue
    out.append('(when (= (pick) "%s") (println "%s" (%s)))' % (nm, nm, nm))
    if nm not in throwing: out.append('(when (= (pick) "ok") (println "%s" (%s)))' % (nm, nm))
for k in range(1, 7):
    out.append('(when (= (pick) "alloc-p%d") (println "alloc-p%d" (run-tracked p%d) @alloc-r))' % (k, k, k))
open(sys.argv[2], 'w').write('\n'.join(out) + '\n')
PY
[ -s "$W/drv.vs" ] || { echo "BAD  driver: not generated from $T"; exit 1; }
cd "$VSDIR" || exit 2
out="$(cd "$W" && VALUESCRIPT_PATH="$B" timeout 400 "$VSDIR/bin/vs" compile drv.vs -o drv.wasm 2>&1)"; rc=$?
[ "$rc" = 0 ] && [ -s "$W/drv.wasm" ] || { no compile "rc=$rc $(printf '%s' "$out" | grep -m2 -E '^(V|X|G) ' | tr '\n' '|')"; echo "PROBE-LONG-RUNG: $n checks, $bad bad"; exit 1; }
"${V[@]}" "$W/drv.wasm" > "$W/v.log" 2>&1 && ok "compile validates" || no "compile validates" "INVALID MODULE: $(head -c 160 "$W/v.log")"

want_ok='p1 19999900000
p2 59999700000
p3 2000000
p4 200000
p5 200000
p6 100000.0
mul-2-62 4611686018427387904
add-min -9223372036854775808
sub-min -9223372036854775808
max-long 9223372036854775807
u-add -9223372036854775808
u-mul 0
u-sub 9223372036854775807
u-inc -9223372036854775808
u-dec 9223372036854775807
exact-2-53 9007199254740993
i32-plus 2147483648
i32-min -2147483648
i32-min-1 -2147483649
big-lit-sum 30000000000
big-lit-neg [-12000000000 :neg]
big-lit-cmp [:lt :eq]
big-lit-edge 9223372036854775807
big-lit-min -9223372036854775808
mix-acc-dbl 4.0
mix-mul 1.0
mix-sub -1.5
cmp-mixed [:lt :ge :gt :lt]
cmp-long [:eq :eq :le :le]
preds [1 1 1 1 0 1 1 0]
edge-str 40-42
edge-vec [3000000000000]
edge-lit [5 6]
edge-boxed-bound [10 0 70000]'
got="$(cd "$W" && timeout 300 "${WT[@]}" drv.wasm ok 2> "$W/ok.err")"; rc=$?
if diff <(printf '%s\n' "$want_ok") <(printf '%s\n' "$got") > "$W/ok.diff"; then ok "values: all $(printf '%s\n' "$want_ok" | wc -l) shapes answer Clojure's value"
else no "values" "rc=$rc $(head -c 300 "$W/ok.diff" | tr '\n' '|') $(grep -m1 -E 'trap|LEG|error' "$W/ok.err" | head -c 160)"; fi

for s in ov-mul ov-add ov-add-neg ov-sub ov-mul-min-neg1 ov-mul-neg1-min ov-inc ov-dec ov-big-lit; do
  (cd "$W" && timeout 300 "${WT[@]}" drv.wasm "$s" > "$W/$s.out" 2> "$W/$s.err")
  if grep -q 'java.lang.ArithmeticException' "$W/$s.err" && grep -q 'integer overflow' "$W/$s.err"; then ok "overflow $s throws ArithmeticException \"integer overflow\""
  else no "overflow $s" "out=[$(head -c 60 "$W/$s.out")] err=[$(head -c 160 "$W/$s.err" | tr '\n' ' ')]"; fi
done

for k in 1 2 3 4 5 6; do
  r="$(cd "$W" && timeout 300 "${WT[@]}" drv.wasm "alloc-p$k" 2> "$W/alloc$k.err")"
  cnt="$(printf '%s' "$r" | awk '{print $2}')"
  if [[ "$cnt" =~ ^[0-9]+$ ]] && [ "$cnt" -lt 1000 ]; then ok "alloc P$k: $cnt blocks over 200,000 iterations (< 1000)"
  else no "alloc P$k" "[$r] (the checked tower makes a fresh box per op: expected on a builder without the rung)"; fi
done
echo "PROBE-LONG-RUNG: $n checks, $bad bad"
[ "$bad" = 0 ]

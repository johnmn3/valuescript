#!/usr/bin/env bash
# probe-long-rung-param.sh <builder.wasm> [<vs-dir>] — the long rung's unproven-parameter edge (L12 C4-1b) as plain programs, no `try`.
#          probe-long-rung-param.sh --jvm                (JVM Clojure's answers for the same shapes: JVM_CP=<clojure.jar>:<spec.alpha.jar>:<core.specs.jar>)
#
# jit_long_rung_param_test.vs is the contract (deftests). A deftest harness binds host values in lets, and every such binding is a hold
# (`r.h` / `r.l`, vs/docs/abi.md "The binding-site holds"): a builder whose runtime has no such legs (the committed builder before a chain
# carrying L04 MF1, or a member link over it) links them as `LEG!r.h` trap stubs and the harness traps before it asserts anything. This probe
# therefore runs the SAME shapes (the test file's defns, its zero-argument rows) as one program whose frames bind nothing host-typed, each row
# selected by the command line (`*command-line-args*`), and checks the same facts:
#   values     every row prints JVM Clojure 1.12.0's answer (the test file's expected values; `--jvm` prints the JVM's own);
#   throws     each throwing row ends uncaught with the JVM's exception class (ClassCastException / NullPointerException on a non-number, the
#              tower's ArithmeticException "integer overflow" on a long overflow: the JVM's text is "long overflow", the class matches);
#   alloc      count-to / sum-to over a long parameter, 200,000 iterations, allocate under 1,000 slab blocks (vs.core/start-alloc-tracking).
# A row whose run traps in `LEG!r.h` / `LEG!r.l` (a builder whose runtime lacks the hold legs, and a frame that binds a host-typed value: the
# BOXED arm of a guarded frame with a let of arithmetic over its params is one) is `WALLED`, named, never `ok` and never counted bad: it is that
# builder's limit, not the unit's, and the deftests carry the row on a builder with the legs.
# The compile is validate-by-default (`vs compile`, rc 66 on an invalid module), so a module wasm-validate refuses is a BAD row. Every line is
# `ok <label>` or `BAD <label>: <what it printed>`; the last is `PROBE-LONG-RUNG-PARAM: <n> checks, <bad> bad, <w> walled`; the exit code is 1 when any is
# bad. Run it in the background (a compile + ~25 runs, minutes a builder): rule 5.
#   from vs/:  bash test/xfail/jit-backend/probe-long-rung-param.sh                                 # the committed builder: RED (the alloc rows)
#              bash test/xfail/jit-backend/probe-long-rung-param.sh <work>/link/all.wasm            # a member link of the emitter sources
set -uo pipefail
export PATH=/opt/node24/bin:$PATH
if [ "${1:-}" = "--jvm" ]; then JVM=1; shift; else JVM=0; fi
VSDIR="${2:-$(cd "$(dirname "$0")/../../.." && pwd)}"
B="${1:-$VSDIR/src/vs/kernel/wasm/valuescript.wasm}"
T="$VSDIR/test/xfail/jit-backend/jit_long_rung_param_test.vs"
if [ -n "${PROBE_KEEP:-}" ]; then W="$PROBE_KEEP"; mkdir -p "$W"; else W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT; fi   # PROBE_KEEP=<dir>: keep the driver, the module and the stderr files there
WT=(wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/)
V=(wasm-validate --enable-threads --enable-exceptions --enable-multi-memory)
n=0; bad=0; walled=0
ok()  { n=$((n + 1)); echo "ok   $1"; }
no()  { n=$((n + 1)); bad=$((bad + 1)); echo "BAD  $1: $2"; }
wl()  { n=$((n + 1)); walled=$((walled + 1)); echo "WALLED $1: $2"; }
# trapped <err-file>: the trap's backtrace names a LEG! stub (drv.names: index<TAB>name)
trapped() { local f; for f in $(grep -o '<wasm function [0-9]*>' "$1" | grep -o '[0-9]*'); do awk -v n="$f" '$1 == n && $2 ~ /^LEG!/ {found = 1} END {exit !found}' "$W/drv.names" && return 0; done; return 1; }

# the driver: the shapes (defn- -> defn, declare kept) and every zero-argument row, selected by argv; --jvm writes the Clojure script instead
python3 - "$T" "$W/drv.vs" "$JVM" <<'PY'
import re, sys
src = open(sys.argv[1]).read()
jvm = sys.argv[3] == '1'
body = '(defn- count-to' + src.split('(defn- count-to', 1)[1]
body = body.split(';; ── the allocation half')[0] + '\n' + '(defn- alloc-count' + src.split('(defn- alloc-count', 1)[1].split('(defn- blocks-allocated')[0]
forms = [f.strip() for f in re.split(r'\n(?=\()', body)]
shapes, rows = [], []
for f in forms:
    f = '\n'.join(l for l in f.split('\n') if not l.startswith(';;')).strip()
    if not f.startswith('('): continue
    m = re.match(r'\(defn- (\S+) \[\]', f)
    if m: rows.append(m.group(1))
    shapes.append(f.replace('(defn- ', '(defn ', 1) if f.startswith('(defn-') else f)
alloc = [r for r in rows if r.startswith('alloc-')]
rows = [r for r in rows if not r.startswith('alloc-')]
if jvm:
    out = ['(ns rows)'] + shapes + ['(defn show [label thunk] (println label "=>" (try (pr-str (thunk)) (catch Throwable t (str "THROWS " (.getName (class t)) " | " (.getMessage t))))))']
    out += ['(show "%s" %s)' % (r, r) for r in rows]
else:
    out = ['(defn pick [] (first *command-line-args*))'] + shapes
    out += ['(def alloc-r (atom nil))',
            '(defn sum-allocs [rows] (reduce (fn [s row] (+ s (:allocs row))) 0 rows))',
            '(defn run-tracked [f] (vs.core/start-alloc-tracking) (reset! alloc-r (f)) (sum-allocs (vs.core/stop-alloc-tracking)))']
    for r in rows:
        out.append('(when (= (pick) "%s") (println "%s" (%s)))' % (r, r, r))
    for r in alloc:
        out.append('(when (= (pick) "%s") (println "%s" (run-tracked %s) @alloc-r))' % (r, r, r))
open(sys.argv[2], 'w').write('\n'.join(out) + '\n')
PY
[ -s "$W/drv.vs" ] || { echo "BAD  driver: not generated from $T"; exit 1; }
[ -n "${PROBE_DRIVER_ONLY:-}" ] && exit 0   # the driver only (probe-long-rung-param-parity.sh compiles it itself)
if [ "$JVM" = 1 ]; then
  [ -n "${JVM_CP:-}" ] || { echo "BAD  --jvm needs JVM_CP=<clojure.jar>:<spec.alpha.jar>:<core.specs.alpha.jar>"; exit 1; }
  cd "$W" && timeout 120 java -cp "$JVM_CP" clojure.main drv.vs 2>&1 | grep -v '^Picked up'; exit 0
fi
cd "$VSDIR" || exit 2
out="$(cd "$W" && VALUESCRIPT_PATH="$B" timeout 400 "$VSDIR/bin/vs" compile drv.vs -o drv.wasm 2>&1)"; rc=$?
[ "$rc" = 0 ] && [ -s "$W/drv.wasm" ] || { no compile "rc=$rc $(printf '%s' "$out" | grep -m2 -E '^(V|X|G) ' | tr '\n' '|')"; echo "PROBE-LONG-RUNG-PARAM: $n checks, $bad bad, $walled walled"; exit 1; }
"${V[@]}" "$W/drv.wasm" > "$W/v.log" 2>&1 && ok "compile validates" || no "compile validates" "INVALID MODULE: $(head -c 160 "$W/v.log")"

want_ok='row-long [10 0 0 70000 499500 610 65536 2147516416]
row-mutual [true false true true false]
row-recur [0 0 -3]
row-double [5 3 5.0 5.0 610.0 false]
row-double-step [-0.5]
row-bigint [5 55N]
row-ratio [3]
via-long [21 0 196605 196608 6442450941 -6442450944 9000000000 -3]
via-let-long [22 1 196606 196609 6442450942 -6442450943 9000000001 -2]
via-let-i32 [22 1 196606 196609 6442450942 -6442450943 -2]
via-add-let-i32 [12 6 131078 8589934594 -4294967296]
via-add-long [6 3 65539 4294967297 3000000004 -2147483648]
via-add-let-long [12 6 131078 8589934594 6000000008 -4294967296]
via-boxed-read [5 :neg 3000000000 0 65535 :neg]
via-tag ["s1" :big "s-2" "s0" :big "s2"]
via-double [4.5 -1.5 6.0]
via-let-double [5.5 -0.5 7.0]
via-mixed [13.0 13.0 17.0 17.0]
via-echo-double [2.5 :neg 7N 1/2]
via-bigint [9N 300000000000000000000N]
via-let-bigint [10N 5/2]
via-add-bigint [12N 12N]
via-tag-non-long ["s1.5" "s2" "s1/2"]
row-down-long [15 0 0 5000050000]
row-down-other [12.5 15N 9/2]
via-capture [9 0 -12 210000 6442450941]
via-capture-other [7.5 15N]'
while IFS= read -r line; do
  r="${line%% *}"; want="${line#* }"
  got="$(cd "$W" && timeout 300 "${WT[@]}" drv.wasm "$r" 2> "$W/$r.err")"; rc=$?
  if [ "$got" = "$r $want" ]; then ok "value $r"
  elif [ "$rc" != 0 ] && trapped "$W/$r.err"; then wl "value $r" "rc=$rc trap in a LEG! stub (the binding-site hold legs: a builder carrying the tree runs it)"
  else no "value $r" "rc=$rc want [$r $want] got [$(printf '%s' "$got" | head -c 300)] $(grep -m1 -E 'trap|error|RUN-TRIP' "$W/$r.err" | head -c 160)"; fi
done <<< "$want_ok"

for s in thr-str:ClassCastException thr-nil:NullPointerException thr-kw:ClassCastException thr-nil-arg:NullPointerException thr-let-kw:ClassCastException thr-let-nil:NullPointerException thr-let-str:ClassCastException thr-tag-nil:NullPointerException thr-down-nil:NullPointerException thr-down-str:ClassCastException ov-scale:ArithmeticException ov-add3:ArithmeticException ov-add3-b:ArithmeticException ov-let-scale:ArithmeticException ov-let-add:ArithmeticException ov-let-mul:ArithmeticException; do
  r="${s%%:*}"; cls="java.lang.${s##*:}"
  (cd "$W" && timeout 300 "${WT[@]}" drv.wasm "$r" > "$W/$r.out" 2> "$W/$r.err")
  if grep -q "$cls" "$W/$r.err"; then ok "throws $r: $cls"
  elif trapped "$W/$r.err"; then wl "throws $r" "trap in a LEG! stub (the binding-site hold legs)"
  else no "throws $r" "want $cls; out=[$(head -c 60 "$W/$r.out")] err=[$(head -c 200 "$W/$r.err" | tr '\n' ' ')]"; fi
done
grep -q 'integer overflow' "$W/ov-scale.err" && ok "ov-scale's message is the tower's: integer overflow" || no "ov-scale message" "[$(head -c 200 "$W/ov-scale.err" | tr '\n' ' ')]"

for k in alloc-count alloc-sum; do
  r="$(cd "$W" && timeout 300 "${WT[@]}" drv.wasm "$k" 2> "$W/$k.err")"
  cnt="$(printf '%s' "$r" | awk '{print $2}')"
  if [[ "$cnt" =~ ^[0-9]+$ ]] && [ "$cnt" -lt 1000 ]; then ok "$k: $cnt blocks over 200,000 iterations (< 1000)"
  else no "$k" "[$r] (the checked tower makes a fresh box per op: expected on a builder without the parameter edge)"; fi
done
echo "PROBE-LONG-RUNG-PARAM: $n checks, $bad bad, $walled walled"
[ "$bad" = 0 ]

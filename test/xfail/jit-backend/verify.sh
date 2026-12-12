#!/bin/bash
# verify.sh <builder.wasm> [<vs-dir>] — the work L12 (jit-backend) verification leg, parameterised (audit L12-round2 section 7, M6;
# extended in round 5 for B1 / M1-M5). Run it on a builder that carries the tree: a chain's GEN-2 of a tip >= the work's tip (emitter +
# analyzer + ports from the tree). A gen-1 is a program builder only (it compiles and links; every gen-1 traps in drophc under
# member-check), so the leg runs programs through `vs`, never member-check. From a worktree's vs/:
#     bash test/xfail/jit-backend/verify.sh <chain>/<cNN>/gen2.wasm
# Every line is `ok <label>` or `BAD <label>: <what it printed>`; the last line is `VERIFY: <n> checks, <bad> bad` and the exit code
# is 1 when any is bad. No check sleeps or polls; the whole leg runs in the foreground only on a quiet box -- run it with
# run_in_background and read the log. Expected values were measured on JVM Clojure 1.12.0 (2026-10-14)
# or are the compile contract (rc 75 / 77 and the message). VERIFY_ONLY=<regex> runs only the prog / refuse rows whose label matches
# (and skips the probes and the suites): the mechanics check, e.g. VERIFY_ONLY='^(b1-fn|c3-|m5-)'.
set -uo pipefail
export PATH=/opt/node24/bin:$PATH
B="${1:?usage: verify.sh <builder.wasm> [<vs-dir>]}"
T="${2:-$(cd "$(dirname "$0")/../../.." && pwd)}"
export VALUESCRIPT_PATH="$B"
cd "$T" || exit 2
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
V=(wasm-validate --enable-threads --enable-exceptions --enable-multi-memory)
n=0; bad=0
ok()  { n=$((n + 1)); echo "ok   $1"; }
bad() { n=$((n + 1)); bad=$((bad + 1)); echo "BAD  $1: $2"; }
# prog <label> <expected stdout> <source>: compile the one-file program, validate it, run it, compare the output
prog() {
  local label="$1" want="$2" src="$3" out rc
  [ -z "${VERIFY_ONLY:-}" ] || [[ "$label" =~ $VERIFY_ONLY ]] || return 0
  printf '%s\n' "$src" > "$W/p.vs"
  out="$(cd "$W" && timeout 120 "$T/bin/vs" compile p.vs -o p.wasm 2>&1)"; rc=$?
  [ "$rc" = 0 ] || { bad "$label" "compile rc=$rc $(printf '%s' "$out" | grep -m2 -E '^(V|X|G) ' | tr '\n' '|')"; return; }
  "${V[@]}" "$W/p.wasm" > "$W/v.log" 2>&1 || { bad "$label" "INVALID MODULE: $(head -c 140 "$W/v.log")"; return; }
  out="$(cd "$W" && timeout 60 wasmtime run -W threads=y -W shared-memory=y -W exceptions=y --dir .::/ p.wasm 2>&1)"
  [ "$out" = "$want" ] && ok "$label" || bad "$label" "printed [$out] want [$want]"
}
# refuse <label> <rc> <message> <source>: compile must fail with that rc and message
refuse() {
  local label="$1" want="$2" msg="$3" src="$4" out rc
  [ -z "${VERIFY_ONLY:-}" ] || [[ "$label" =~ $VERIFY_ONLY ]] || return 0
  printf '%s\n' "$src" > "$W/p.vs"
  out="$(cd "$W" && timeout 120 "$T/bin/vs" compile p.vs -o p.wasm 2>&1)"; rc=$?
  [ "$rc" = "$want" ] && printf '%s' "$out" | grep -qF "$msg" && ok "$label" || bad "$label" "rc=$rc $(printf '%s' "$out" | grep -m1 -E '^(X|V|G) ')"
}
# compiles <label> <source>: the program must compile (rc 0) to a valid module; it is not run
compiles() {
  local label="$1" src="$2" out rc
  [ -z "${VERIFY_ONLY:-}" ] || [[ "$label" =~ $VERIFY_ONLY ]] || return 0
  printf '%s\n' "$src" > "$W/p.vs"
  out="$(cd "$W" && timeout 120 "$T/bin/vs" compile p.vs -o p.wasm 2>&1)"; rc=$?
  [ "$rc" = 0 ] || { bad "$label" "compile rc=$rc $(printf '%s' "$out" | grep -m2 -E '^(V|X|G) ' | tr '\n' '|')"; return; }
  "${V[@]}" "$W/p.wasm" > "$W/v.log" 2>&1 && ok "$label" || bad "$label" "INVALID MODULE: $(head -c 140 "$W/v.log")"
}
pr() { printf '(println %s)' "$1"; }

# C1 / C2: a multi-arity defn in any nested position; the capturing shapes take the `rd:` var path
prog c1-when '[1 2]' '(when true (defn f1 ([a] 1) ([a b] 2))) (println [(f1 1) (f1 1 2)])'
prog c1-if '[1 2]' '(if true (defn f2 ([a] 1) ([a b] 2))) (println [(f2 1) (f2 1 2)])'
prog c1-let '[1 2]' '(let [x 1] (defn f3 ([a] 1) ([a b] 2))) (println [(f3 1) (f3 1 2)])'
prog c1-do '[1 2]' '(do (defn f4 ([a] 1) ([a b] 2)) (println [(f4 1) (f4 1 2)]))'
prog c1-defn-body '[1 2]' '(defn g [] (defn h ([x] 1) ([x y] 2)) [(h 1) (h 1 2)]) (println (g))'
prog c1-capture '[7 2]' '(let [x 7] (when true (defn gk ([a] x) ([a b] 2))) (println [(gk 1) (gk 1 2)]))'
prog c1-capture1 '7' '(let [x 7] (defn gk2 [a] x) (println (gk2 1)))'
# M4: the branch-pick VALUE (JVM: the arm that RAN defines the var) and the single-arity form of it
prog m4-pick-multi '[3 4]' '(if false (defn pm ([a] 1) ([a b] 2)) (defn pm ([a] 3) ([a b] 4))) (println [(pm 1) (pm 1 2)])'
prog m4-pick-multi-true '[1 2]' '(if true (defn pmt ([a] 1) ([a b] 2)) (defn pmt ([a] 3) ([a b] 4))) (println [(pmt 1) (pmt 1 2)])'
prog m4-pick-single '2' '(if false (defn pf [] 1) (defn pf [] 2)) (println (pf))'
prog m4-pick-single-true '1' '(if true (defn pt [] 1) (defn pt [] 2)) (println (pt))'
# hoist (round 3) and the unbound-var call (round 4)
prog hoist-unbound 'false' '(when false (defn hz1 [a] 1)) (println (bound? (var hz1)))'
prog unbound-call 'Attempting to call unbound fn: #'"'"'user/zz' '(declare zz) (println (try (zz 1) (catch Exception e (ex-message e))))'
# C3 / C8 (analyzer): refusals with Clojure's messages, rc 75; legal sets compile and answer; a language / cljs namespace is not checked
refuse c3-nil-head 75 "Can't call nil" '(nil 1)'
refuse c8-fixed-above 75 "Can't have fixed arity function with more params than variadic function" '(defn c2-pad-no-one ([x y] :fixed) ([x & xs] :variadic))'
refuse c8-same-arity 75 "Can't have 2 overloads with same arity" '(fn ([x] 1) ([y] 2))'
refuse c8-two-variadic 75 "Can't have more than 1 variadic overload" '(fn ([& a] 1) ([x & b] 2))'
prog c8-legal '[:f :v]' '(defn ok2 ([a b] :f) ([x y & xs] :v)) (println [(ok2 1 2) (ok2 1 2 3)])'
refuse c8-vs-ns 75 "Can't have fixed arity function with more params than variadic function" '(ns vs.lang-x) (defn q ([x y] :f) ([x & xs] :v))'   # unit N: no namespace is exempt
compiles m5-cljs-dialect '(--vs-dialect "cljs") (defn c2 ([x y] :fixed) ([x & xs] :variadic))'
# C7 / B1: every spelling of an immediately-applied closure of five or more captures is a VALID module and answers
L='(let [a 1 b 2 c 3 d 4 e 5] '
prog b1-fn '15' "$(pr "$L((fn [] (+ a b c d e))))")"
prog b1-fn-star '15' "$(pr "$L((fn* [] (+ a b c d e))))")"
prog b1-named '15' "$(pr "$L((fn nm [] (+ a b c d e))))")"
prog b1-qualified '15' "$(pr "$L((clojure.core/fn [] (+ a b c d e))))")"
prog b1-map-body 'true' "$(pr "(= {:a 1 :b 2 :c 3 :d 4 :e 5} $L((fn [] {:a a :b b :c c :d d :e e}))))")"
prog b1-set-body 'true' "$(pr "(= #{1 2 3 4 5} $L((fn [] #{a b c d e}))))")"
prog b1-vector-map-body 'true' "$(pr "(= [1 2 3 4 5 {:k 1}] $L((fn [] [a b c d e {:k 1}]))))")"
prog b1-recur-body '18' "$(pr "$L((fn [] (loop [i 0 acc 0] (if (< i 3) (recur (inc i) (+ acc a)) (+ acc a b c d e))))))")"
prog b1-rest-param '17' "$(pr "$L((fn [& r] (+ a b c d e (count r))) 8 9))")"
prog b1-destructuring '45' "$(pr "$L((fn [[x y]] (+ x y a b c d e)) [10 20]))")"
prog b1-one-param '25' "$(pr "$L((fn [x] (+ x a b c d e)) 10))")"
prog b1-width-8 '36' "$(pr "(let [a 1 b 2 c 3 d 4 e 5 f 6 g 7 h 8] ((fn* [] (+ a b c d e f g h))))")"
prog b1-width-12 '78' "$(pr "(let [a 1 b 2 c 3 d 4 e 5 f 6 g 7 h 8 i 9 j 10 k 11 l 12] ((fn* [] (+ a b c d e f g h i j k l))))")"
prog b1-in-defn '15' '(defn f [a b c d e] ((fn* [] (+ a b c d e)))) (println (f 1 2 3 4 5))'

# the work's probes (each prints its own verdict; PASS/ok is the success)
[ -z "${VERIFY_ONLY:-}" ] || { echo "VERIFY: $n checks, $bad bad (VERIFY_ONLY=$VERIFY_ONLY: probes and suites skipped)"; [ "$bad" = 0 ]; exit; }
for p in probe-arity-refusal probe-call-head-nil probe-gap-names probe-validate-jit-tests probe-nested-defn-direct; do
  [ -f "test/xfail/jit-backend/$p.sh" ] || continue
  if out="$(bash test/xfail/jit-backend/$p.sh 2>&1)"; then ok "probe $p: $(printf '%s' "$out" | tail -1)"; else bad "probe $p" "$(printf '%s' "$out" | tail -2 | tr '\n' '|')"; fi
done

# test directories: expected PASS = nested_multi_arity (5) nested_defn_capture (7) nested_defn_straight nested_defn_branch unbound_call
# closure_width (16) jit_closure_width_invalid (2) compile_refusals; RED BY DESIGN: jit_perf_gate p1..p6, protocol_dispatch_bench, jit_closure_width_dsl
echo "--- VS_TEST_DIR=test/xfail/jit-backend"; VS_TEST_DIR=test/xfail/jit-backend timeout 1500 bin/vs test -v 2>&1 | tail -25
echo "--- bin/vs test jit_ (expect files=6 pass=6 on a landed builder)"; bin/vs test jit_ 2>&1 | tail -3
echo "--- kl_c2 (expect every file PASS on a builder carrying the ports)"; VS_TEST_DIR=test/xfail/kernel-layers bin/vs test -v kl_c2 2>&1 | tail -12
# plan section 4: every default-suite JIT test compiles to a module wasm-validate accepts
for f in test/vs/jit_*_test.vs; do
  if bin/vs compile "$f" -o "$W/j.wasm" > "$W/j.log" 2>&1 && "${V[@]}" "$W/j.wasm" > "$W/jv.log" 2>&1; then ok "validate $f"; else bad "validate $f" "$(head -c 120 "$W/j.log" "$W/jv.log" | tr '\n' ' ')"; fi
done
echo "--- gates (the dsl-port-gate legs and the battery are the integrator's: bash scripts/dsl-port-gate boot program-runtime; bash scripts/gate-battery)"
echo "VERIFY: $n checks, $bad bad"
[ "$bad" = 0 ]

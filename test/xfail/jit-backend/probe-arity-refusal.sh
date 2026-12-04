#!/bin/bash
# L12 C8 gate line: a multi-arity fn whose arity set JVM Clojure refuses is refused at compile time in a user namespace,
# with Clojure's message (ruling 2026-10-14 on C8: vs/docs/semantics.md gives user namespaces Clojure's
# semantics). MEASURED on JVM Clojure 1.12.0 (clojure.main, 2026-10-14):
#   (fn ([a b] 1) ([x & b] 2))  -> CompilerException / RuntimeException: Can't have fixed arity function with more params
#                                  than variadic function   (named fn, defn, letfn, defmacro alike)
#   (fn ([x] 1) ([y] 2))        -> Can't have 2 overloads with same arity
#   (fn ([& a] 1) ([x & b] 2))  -> Can't have more than 1 variadic overload
# The shapes are the ones the tests asserted a runtime dispatch for (each row names the file and deftest it replaces;
# those rows asserted ClojureScript's count dispatch, the wrong contract for a user namespace). Each is compiled as a
# one-form file; PASS needs rc != 0 and the message. Run from vs/: bash test/xfail/jit-backend/probe-arity-refusal.sh
set -uo pipefail
VS="$(cd "$(dirname "$0")/../../.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
F="Can't have fixed arity function with more params than variadic function"
rows=(
  "jit_variadic_reach_test.vs nf1-f2|(defn nf1-f2 ([x & xs] xs) ([x y] :fixed))|$F"
  "kl_c2_arity_dispatch_test.vs variadic-first-fixed-wins|(defn c2-variadic-first ([x & xs] :variadic) ([x y] :fixed))|$F"
  "kl_c2_arity_dispatch_test.vs fixed-first-control|(defn c2-fixed-first ([x y] :fixed) ([x & xs] :variadic))|$F"
  "kl_c2_arity_dispatch_test.vs three-arity-variadic-middle|(defn c2-three-arity ([a] :one) ([x & xs] :variadic) ([x y] :fixed))|$F"
  "kl_c2_arity_dispatch_test.vs pad-one-short-hits-fixed-one-arity|(defn c2-pad-one ([a] :one) ([x & xs] :variadic) ([x y] :fixed))|$F"
  "kl_c2_arity_dispatch_test.vs pad-one-short-hits-fixed-one-arity-variadic-last|(defn c2-pad-two ([a] :one) ([x y] :fixed) ([x & xs] :variadic))|$F"
  "kl_c2_arity_dispatch_test.vs pad-one-short-no-fixed-arm (D2d)|(defn c2-pad-no-one ([x y] :fixed) ([x & xs] :variadic))|$F"
  "kl_c2_reader_probes_test.vs fixed-above-rest-count|(defn k ([a & r] :rest) ([a b c] :three))|$F"
  "kl_c2_reader_probes_test.vs wide-fixed-beside-rest|(defn w9 ([a b c d e f g h i] :nine) ([a & r] [:rest (count r)]))|$F"
  "kl_c2_wide_arms_test.vs wide8-closure-free-beside-rest|(defn w8 ([a b c d e f g h] :eight) ([a & r] [:rest (count r)]))|$F"
  "kl_c2_wide_arms_test.vs wide-arm-through-a-value|(defn wv ([a b c d e f g h i] :nine) ([a & r] [:rest (count r)]))|$F"
  "kl_c2_wide_arms_test.vs two-wide-arms-one-name (two-r rows)|(defn two-r ([a b c d e f g h i] :nine) ([a b c d e f g h i j] :ten) ([a & r] [:rest (count r)]))|$F"
  "Clojure: same arity twice|(fn ([x] 1) ([y] 2))|Can't have 2 overloads with same arity"
  "Clojure: two variadic arms|(fn ([& a] 1) ([x & b] 2))|Can't have more than 1 variadic overload"
  "Clojure: a named fn|(fn nm ([a b] 1) ([x & b] 2))|$F"
)
n=0; bad=0
for row in "${rows[@]}"; do
  IFS='|' read -r where src msg <<< "$row"; n=$((n + 1))
  printf '%s\n' "$src" > "$T/p.vs"
  out="$("$VS/bin/vs" compile "$T/p.vs" -o "$T/p.wasm" 2>&1)"; rc=$?
  if [ "$rc" != 0 ] && printf '%s' "$out" | grep -qF "$msg"; then echo "ok   $where"; else echo "BAD  $where rc=$rc: $(printf '%s' "$out" | grep -m1 -E '^(X|V|G|L) ' | head -c 160)"; bad=$((bad + 1)); fi
done
# legal sets keep compiling (Clojure answers them): guards
# M5 (audit, round 5): a `--vs-dialect "cljs"` namespace keeps ClojureScript's contract -- it only WARNS (:variadic-max-arity) and its count
# dispatch serves the set (semantics.md: that dialect routes as it always has) -- so the refusal must not fire there. MEASURED by the audit on
# a member link: `X 2 0 2801 Can't have fixed arity function ...`, rc 75, in a cljs namespace; the baseline builder compiled it.
for src in '(defn ok1 ([x & xs] :v) ([a] :one))' '(defn ok2 ([a b] :f) ([x y & xs] :v))' '(defn ok3 ([] :z) ([& r] r))' '(--vs-dialect "cljs") (defn c2 ([x y] :fixed) ([x & xs] :variadic))'; do
  n=$((n + 1)); printf '%s\n' "$src" > "$T/p.vs"
  if "$VS/bin/vs" compile "$T/p.vs" -o "$T/p.wasm" > "$T/c.log" 2>&1; then echo "ok   legal $src"; else echo "BAD  legal $src refused: $(grep -m1 -E '^X ' "$T/c.log")"; bad=$((bad + 1)); fi
done
echo "PROBE-ARITY-REFUSAL: $n rows, $bad bad"
[ "$bad" = 0 ]

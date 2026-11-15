(ns kl-c2-value-paths-test
  "JIT-01 - C5/C6/C7/C8: the dispatch rule holds through the fn's value (let-bound, apply, mapv, reduce), through the fn's var (#'f, (var f)), and for self-calls across arities; a no-arm call throws the catchable clojure.lang.ArityException."
  (:require [clojure.test :refer [deftest is testing]]))

;; L01 kernel-layers. Constraints C5 (R3 - a call no arm can take throws the
;; catchable clojure.lang.ArityException whose message begins
;; "Wrong number of args (N) passed to", on the static path, through a value,
;; through apply and through the var; program_runtime.vs arity_throw,
;; boot.vs F18, evidence-ten-readers.md:1919), C6 (the rule holds through the
;; fn's VALUE by name: let-bound, apply, mapv, reduce - Clojure: the var's value
;; is one RestFn object dispatching by count wherever invoked), C7 (the rule
;; holds through the fn's VAR: (#'f ...) and ((var f) ...) dispatch by count,
;; pack the rest, and throw the arity error, exactly as the name does -
;; Clojure Var.invoke derefs and invokes), C8 (self-calls across arities follow
;; the rule; guards the ma_walk/self_def re-pointing the C2 rewrite rides on).
;; Leg: linked-program on the scratch gen-1 (master plan section 5).
;;
;; Two deftests of the C7/C5 var arms are NOT in this file: `(#'r2 1 2)` and
;; `(#'fv 1)` trip RUN-TRIP on the committed builder (a trip no `try` catches),
;; and a trip kills the WHOLE program, so one trip anywhere walls every deftest
;; of its file (measured: WALLED(run: form 89 kl-c2-value-paths-test/r2), no
;; per-deftest record for C5/C6/C8). Each lives alone in its own file so this
;; file reports FAIL/PASS per deftest:
;;   kl_c2_var_rest_packs_test.vs   - var-call-rest-defn-packs   (C7, (#'r2 1 2))
;;   kl_c2_var_arity_error_test.vs  - arity-error-through-value-and-var (C5, (#'fv 1))

(defn f ([a b] 2) ([a b & r] (count r)))
(defn f2b ([a] :one) ([a b c & r] [:rest r]))
(defn fv ([a b] :two) ([a b & r] [:rest r]))
(defn sc ([a] (sc a 1 2)) ([a b & r] [a b r]))
(defn sg [a & r] (if (seq r) [a r] (sg a 1 2)))

(defn ae [e]
  [(type e) (clojure.string/starts-with? (ex-message e) "Wrong number of args (")])

(def AE [clojure.lang.ArityException true])

(deftest arity-error-no-arm
  (testing "C5 (guard): a call below every arm throws the catchable ArityException"
    ;; Green today (R2 no-arm, R13 between-arms); guards the C2 rewrite.
    (is (= [AE AE] [(try (f 1) (catch :default e (ae e)))
                    (try (f2b 1 2) (catch :default e (ae e)))]))
    "the arity error lost its class or catchability"))

(deftest arity-error-count-in-message
  (testing "C5 (guard): the message carries the CALL's count (Clojure's `actual`)"
    ;; Green today; the count in the message is the call's count, not an arm's.
    (is (= [true true]
           [(try (f 1) (catch :default e (clojure.string/starts-with? (ex-message e) "Wrong number of args (1) passed to")))
            (try (f2b 1 2) (catch :default e (clojure.string/starts-with? (ex-message e) "Wrong number of args (2) passed to")))]))
    "the arity message lost the call's count"))

(deftest self-call-other-arity
  (testing "C8: a self-call at another arity follows the rule"
    ;; The plan's R5 measured [0 1 2] on the pre-C2 builder -- but that captured an
    ;; ordering quirk: masplit's split defs are walked in source order and va: was
    ;; only registered when the REST def was walked, so the [a] arm's self-call was
    ;; never packed and the link handed the rest arm its third argument raw
    ;; (measured: (= r 2) true, (= r (list 2)) false via (sc 0), while the direct
    ;; call (sc 0 1 2) gives r = (2)). Clojure's answer -- a self-call is a call of
    ;; the var, the plan's own source-of-promise for C8 -- is [0 1 (2)], and C2
    ;; (masplit registering va: itself, section 3 item 1) makes the self-call pack
    ;; like the direct call. Expectation corrected to the Clojure answer.
    (is (= [0 1 '(2)] (sc 0)))
    "self-call across arities broke"))

(deftest self-call-same-rest-arity
  (testing "C8 (guard): a rest arm's self-call with exactly its parameter count packs"
    ;; Green today (R5); guards self_def under the private-leaf rename.
    (is (= [0 '(1 2)] (sg 0)))
    "rest-arm self-call broke"))

(deftest value-let-bound-same-count
  (testing "C6: the rule holds through a let-bound value of the fn"
    ;; Buggy today: [[:rest nil] [:rest (3)] [:rest (3 4)]] (sv_fix wraps the
    ;; value as a 'vfn ' over the rest arm alone, never consulting the fixed
    ;; arms). Clojure/VSv1: [:two [:rest (3)] [:rest (3 4)]].
    (is (= [:two [:rest '(3)] [:rest '(3 4)]] (let [g fv] [(g 1 2) (g 1 2 3) (g 1 2 3 4)])))
    "let-bound value lost the fixed arm at argc=2"))

(deftest apply-by-name-same-count
  (testing "C6: the rule holds through apply"
    ;; Buggy today: [[:rest nil] [:rest (3)] [:rest (3 4)]]. Clojure/VSv1:
    ;; [:two [:rest (3)] [:rest (3 4)]].
    (is (= [:two [:rest '(3)] [:rest '(3 4)]] [(apply fv [1 2]) (apply fv [1 2 3]) (apply fv 1 [2 3 4])]))
    "apply lost the fixed arm at argc=2"))

(deftest hof-by-name-same-count
  (testing "C6: the rule holds through a HOF (mapv)"
    ;; Buggy today: [:two :two] reads [[:rest nil] [:rest nil]]. Clojure/VSv1:
    ;; [:two :two].
    (is (= [:two :two] (mapv fv [1 2] [3 4])))
    "mapv lost the fixed arm at argc=2"))

(deftest reduce-by-name-same-count
  (testing "C6: the rule holds through reduce"
    ;; Buggy today: [:rest nil]. Clojure/VSv1: :two.
    (is (= :two (reduce fv 1 [2])))
    "reduce lost the fixed arm at argc=2"))

(deftest var-call-fixed-and-rest
  (testing "C7: (#'f ...) and ((var f) ...) dispatch by count like the name"
    ;; Buggy today: [:two [:rest 3] :two] reads [:two [:rest 3] :two] - the
    ;; middle is raw (the var's value is minted at RUN time, after the
    ;; compile-time va: registry is gone; the link has no rest-aware rule).
    ;; Clojure: #'f and f dispatch alike.
    (is (= [:two [:rest '(3)] :two] [((var fv) 1 2) (#'fv 1 2 3) (#'fv 1 2)]))
    "var call misdispatched"))

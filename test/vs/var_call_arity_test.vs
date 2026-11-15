(ns var-call-arity-helper)

(defn q4 [a b c d] [:q4 a b c d])

(ns var-call-arity-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Register item 6 (MD-8): calling a function through its var with four arguments failed —
;; var invocation capped at 3 args. MEASURED on fb4555cb (the shipped builder): (#'q4 1 2 3 4)
;; threw "Wrong number of args (4) passed to a fn", as did the 5-arg call, a cross-namespace
;; var call, and a multi-arity var call at its 4-arg arm; a rest defn called through its var
;; threw even at 3 args, its args unpacked. The same calls written by name ran.
;;
;; The mechanism: a defn's fn value ($fnval) is a capture-free closure whose cid is the def's
;; name leaf; the invoke chains span arities 0..3 for a name cid and $calln's name-leaf arm is
;; the arity error by design, so no path served a var call past three. The fix is in
;; program_runtime.vs's sv passes: $sv_callv rewrites a var call at four or more args to a
;; by-name call when $sv_varnm names a known defn no mark forces through the var's value, and
;; $va_varc no longer defers rest-defn var calls to the link's named row (which keys on a name
;; callee a var call never presents), so $va_varpack packs them itself.
;;
;; Residual, same root (banked with the work's report): a var call whose callee is a var VALUE
;; — (apply #'q4 [1 2 3 4]), a let-bound var, a (deref #'q4) result — still caps at 3: those
;; reach $calln with the name-leaf closure in hand and no def name to dispatch by.

(defn q3 [a b c] [:q3 a b c])
(defn q4 [a b c d] [:q4 a b c d])
(defn q5 [a b c d e] [:q5 a b c d e])
(defn r2 [a & rest] [:r2 a rest])
(defn multi
  ([a] [:m1 a])
  ([a b c d] [:m4 a b c d]))
(def held4 (fn [a b c d] [:held a b c d]))

(defn- caught [thunk] (try (thunk) :returned (catch :default e e)))

(deftest var-call-at-most-three-unchanged
  (is (= [:q3 1 2 3] (#'q3 1 2 3)))
  (is (= [:m1 1] (#'multi 1))))

(deftest var-call-fixed-arity-past-three
  (is (= [:q4 1 2 3 4] (#'q4 1 2 3 4)))
  (is (= [:q5 1 2 3 4 5] (#'q5 1 2 3 4 5)))
  (is (= [:q4 1 2 3 4] (#'var-call-arity-helper/q4 1 2 3 4))))

(deftest var-call-multi-arity-past-three
  (is (= [:m4 1 2 3 4] (#'multi 1 2 3 4))))

(deftest var-call-rest-defn
  (is (= [:r2 1 (2 3)] (#'r2 1 2 3)))
  (is (= [:r2 1 (2 3 4 5)] (#'r2 1 2 3 4 5))))

(deftest var-call-def-of-fn-past-three
  (is (= [:held 1 2 3 4] (#'held4 1 2 3 4))))

(deftest var-call-wrong-count-still-arity-error
  (let [e (caught (fn [] (#'q4 1 2 3)))]
    (is (not= :returned e))
    (is (= "Wrong number of args (3) passed to a fn" (ex-message e)))))

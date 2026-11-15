;; gaps: JIT-03 (the post-redef unit, round 6) · constraints: L12 round 6
(ns vs.jit-backend-redef-test {:vs/lang true}
  (:require [clojure.test :refer [deftest is testing]]))

;; A name defined twice: a later `def` of the same name REPLACES the earlier one for every call that runs after it, as
;; Clojure's does (a call goes through the var). The committed builder keeps the FIRST def of a name program-wide
;; (THE LINK resolves a call to a name by its first def at that arity; the inliner keys a body by the first def):
;; (defn pf [] 1) (println (pf)) (defn pf [] 2) (println (pf)) prints "1 1" where Clojure prints "1 2".
;; JVM Clojure 1.12.0 (clojure-1.12.0.jar + spec.alpha 0.5.238 + core.specs.alpha 0.4.74, `java -cp ... clojure.main`,
;; measured 2026-10-14, scratch lanes/L12r6/jvm/redef.clj, log jvm/redef.log):
;;   :pf1 1 2 · :caller :v1 :v2 · :value-ref [2 4 6] [3 6 9] · :self 120 600 · :do :d1 :d2 · :thrice 3 · :declare :declared
;;   :captured-value 1 2 (a var's VALUE read before the redefinition stays the old fn) · :closure 2 · :apply 1 2 2
;; Every value below is captured at top level, in the order the forms run, and asserted after: the file reads the same
;; whether the runner runs a deftest where it is defined or at the end.
;; Leg: a builder carrying program_runtime.vs's post-redef arm ($rp_count / $rp_dup, a chain's gen2):
;;   VALUESCRIPT_PATH=<gen2.wasm> VS_TEST_DIR=test-xfail/jit-backend bin/vs test -v redef   (from vs/)
;; Red-first on the committed builder: see the commit body.

(defn pf1 [] 1)
(def r1 (pf1))
(defn pf1 [] 2)
(def r2 (pf1))

(defn q1 [] :v1)
(defn g1 [] (q1))
(def g1a (g1))
(defn q1 [] :v2)
(def g1b (g1))

(defn q2 [x] (* x 2))
(def m1 (vec (map q2 [1 2 3])))
(defn q2 [x] (* x 3))
(def m2 (vec (map q2 [1 2 3])))

(defn fact [n] (if (< n 2) 1 (* n (fact (dec n)))))
(def f1 (fact 5))
(defn fact [n] (if (< n 2) 100 (* n (fact (dec n)))))
(def f2 (fact 3))

(do (defn pd [] :d1) (def pd1 (pd)) (defn pd [] :d2))
(def pd2 (pd))

(defn p3 [] 1)
(defn p3 [] 2)
(defn p3 [] 3)

(declare pdl)
(defn pdl [] :declared)

(defn pa [] 1)
(def pa-fn pa)
(defn pa [] 2)

(defn pw [] 1)
(def pw-th (fn [] (pw)))
(defn pw [] 2)

(defn pq [] 1)
(def pq1 (apply pq []))
(defn pq [] 2)

(deftest redefinition-replaces-for-the-calls-after-it
  (is (= 1 r1) "before the second def runs the first answers")
  (is (= 2 r2) "after it the second answers (the committed builder: 1)")
  (is (= 2 (pf1)) "and a call in a later form"))

(deftest a-caller-defined-before-the-redefinition-sees-it
  (is (= :v1 g1a) "g1 called before (q1)'s redefinition")
  (is (= :v2 g1b) "g1's call of q1 goes through the var: the same g1 now answers the second q1"))

(deftest a-fn-value-read-after-the-def-is-that-def
  (is (= [2 4 6] m1))
  (is (= [3 6 9] m2) "(map q2 …) after the redefinition maps the second q2"))

(deftest a-recursive-redefinition
  (is (= 120 f1))
  (is (= 600 f2) "the second fact's base case is 100: (fact 3) = 3 * 2 * 100"))

(deftest top-level-do-and-three-definitions
  (is (= :d1 pd1))
  (is (= :d2 pd2))
  (is (= 3 (p3)) "the last of three"))

(deftest declare-then-defn-is-one-definition
  (is (= :declared (pdl))))

(deftest a-var-value-read-before-the-redefinition-stays-old
  (is (= 1 (pa-fn)) "(def pa-fn pa) read the var's value, the first fn")
  (is (= 2 (pa))))

(deftest a-closure-calls-through-the-var
  (is (= 2 (pw-th)) "(fn [] (pw)) made before pw's redefinition answers the second")
  (is (= 1 pq1))
  (is (= 2 (apply pq [])) "apply of the name after the redefinition"))

(let [r (deref *test-results*)]
  (println (str "\njit-backend-redef-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))

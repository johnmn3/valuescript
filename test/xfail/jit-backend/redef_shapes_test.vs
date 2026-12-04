;; gaps: JIT-03 (the post-redef unit, round 6) · constraints: L12 round 6
(ns vs.jit-backend-redef-shapes-test {:vs/lang true}
  (:require [clojure.test :refer [deftest is testing]]))

;; redef_test.vs's rule for the shapes a name's arity set changes with: a multi-arity def redefined as another arity set
;; (the old arities are GONE: Clojure's later def replaces the var, so the first set's arity-1 call is an arity error),
;; and a rest-param def redefined. JVM Clojure 1.12.0 (scratch lanes/L12r6/jvm/redef.clj, jvm/redef.log):
;;   :multi [1 [:a 5]] [2 [:ab 1 2]] :arity · :variadic 3 [3 2 1]
;; Leg and red-first: as redef_test.vs.

(defn pm ([] 1) ([a] [:a a]))
(def pm1 [(pm) (pm 5)])
(defn pm ([] 2) ([a b] [:ab a b]))
(def pm2 [(pm) (pm 1 2)])
(def pm3 (try (pm 1) (catch Exception e :arity)))

(defn pv [& xs] (count xs))
(def pv1 (pv 1 2 3))
(defn pv [& xs] (vec (reverse xs)))
(def pv2 (pv 1 2 3))

(deftest multi-arity-redefined-as-another-arity-set
  (is (= [1 [:a 5]] pm1) "the first set answers before the redefinition")
  (is (= [2 [:ab 1 2]] pm2) "the second set after it")
  (is (= :arity pm3) "arity 1 existed in the first set only: the later def replaced the var, so it is an arity error"))

(deftest rest-param-redefined
  (is (= 3 pv1))
  (is (= [3 2 1] pv2)))

(let [r (deref *test-results*)]
  (println (str "\njit-backend-redef-shapes-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))

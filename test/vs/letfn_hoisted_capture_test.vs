;; gaps: JIT-12 · constraints: EM0/C8
;; A letfn whose fns capture nothing but each other is HOISTED (program_runtime.vs $lf_walk: each fn lifted as a program
;; def, every reference to it in the letfn's body re-tagged to that def's name). A closure in the body that calls one
;; of those fns used to keep the binding's slot in its closedOver after the re-tag, so building the closure read a local
;; the hoist had taken out of the frame. MEASURED on main's builder (9e1619396, 2026-10-18 ET), each shape alone
;; (`vs run`): the module failed validation, `type mismatch: expected i32, found f64` — `f8`, `f9`, `f10` and reitit's
;; -match (reitit.impl, why reitit_test / reitit_frontend_test walled once the letfn stopped gapping); a closure that is
;; let-bound and called in place, and a letfn body that calls the fn directly, validated. JVM Clojure 1.12.0 (`clojure
;; -M`, this box) answers every assertion below.
(ns letfn-hoisted-capture-test
  (:require [clojure.test :refer [deftest is]]))

(defn f8 [pm] (letfn [(m [x] x)] (reduce (fn [_ ps] (m ps)) nil pm)))
(defn f9 [path pm] (letfn [(m [x] x)] (reduce (fn [_ ps] [(m ps) path]) nil pm)))
(defn f10 [path pm] (letfn [(m [x] x)] (mapv (fn [ps] [(m ps) path]) pm)))
(defn -match [path path-map]
  (letfn [(match [x f] (if (fn? f) (f x) (= x f)))]
    (reduce
     (fn [_ [ps f]]
       (when (and (>= (count path) (count ps)) (every? identity (map match path ps)))
         (reduced f)))
     nil path-map)))

(deftest a-closure-handed-on-calls-a-hoisted-letfn-fn
  (is (= 3 (f8 [1 2 3])))
  (is (= [3 :p] (f9 :p [1 2 3])))
  (is (= [[1 :p] [2 :p] [3 :p]] (f10 :p [1 2 3]))))

(deftest reitit-match-shape
  (is (= 2 (-match [:a :b] [[[:a :c] 1] [[:a :b] 2]])))
  (is (= 3 (-match [:a :x] [[[:a keyword?] 3]]))))

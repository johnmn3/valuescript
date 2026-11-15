(ns expansion-hygiene-excluded-core-test
  "Expansions name clojure.core's functions as Clojure's do — syntax-quote writes clojure.core/seq, concat, list, apply,
   vec, set, hash-map (LispReader's sqExpandList); the core macros' expansions (for, extend-protocol / extend-type's
   method table writes, binding, with-redefs, areduce, amap, …) go through -core-sym — so a namespace that excludes a
   core name and defines its own, as eve's coll/protocols adapter eve.core does (seq first rest count nth assoc …),
   compiles and answers as Clojure. MEASURED before (eve-residence-unfuck, 2026-10-28, on a builder carrying only the
   defprotocol half of this fix): eve.core refused at its (defn assoc …), `X 2 0 9073 Unable to resolve symbol: assoc
   in this context` — extend-protocol's table write `(swap! P (fn [r] (assoc r …)))` named the namespace's assoc."
  (:refer-clojure :exclude [seq first rest count nth assoc swap! concat list vec])
  (:require [clojure.test :refer [deftest is testing]]))

(defprotocol IThing (-thing [o]))

(extend-protocol IThing
  nil (-thing [_] :nil)
  Object (-thing [o] [:obj o]))

(defn seq [_] :mine)
(defn first [_] :mine)
(defn rest [_] :mine)
(defn count [_] :mine)
(defn nth [_ _] :mine)
(defn assoc [_ _ _] :mine)
(defn swap! [_ _] :mine)
(defn concat [& _] :mine)
(defn list [& _] :mine)
(defn vec [_] :mine)

(deftest syntax-quote-names-clojure-core
  (testing "a syntax-quote in run-time code builds its list through clojure.core's seq / concat / list"
    (let [x 1]
      (is (= (clojure.core/list 'expansion-hygiene-excluded-core-test/f 1 2)
             `(f ~x ~@[2])))
      (is (= [1 2] `[~x ~@(clojure.core/list 2)])))))

(deftest for-names-clojure-core
  (testing "for walks its collection through clojure.core's seq / first / rest"
    (is (= [2 4 6] (clojure.core/vec (for [x [1 2 3]] (* 2 x)))))))

(deftest extend-protocol-names-clojure-core
  (testing "the protocol's method table is written through clojure.core's swap! / assoc"
    (is (= :nil (-thing nil)))
    (is (= [:obj 5] (-thing 5)))))

(deftest the-namespace-keeps-its-own
  (is (= :mine (seq [1])))
  (is (= :mine (assoc {} :a 1))))

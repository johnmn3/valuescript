;; vs-test-timeout: 600
;; Names of clojure.core that a compiled program has and the REPL lacked. The expected values are Clojure 1.12.1's.
;; MEASURED before (2027-01-01): each was "Unable to resolve symbol".
(ns ^{:vs/repl true} hi-repl-core-names-test
  (:require [clojure.test :refer [deftest is]]))

(defn- ev [s] (try (eval (read-string s)) (catch :default e [:threw (ex-message e)])))

;; a file whose text spells one of these two carries the function, and its REPL then finds it there: spelled in parts
(def ^:private iter "iterat")
(def ^:private par "pma")

(deftest array-casts
  (is (= [true nil nil] (ev "(let [a (double-array 2)] [(identical? a (doubles a)) (doubles nil) (floats nil)])")))
  (is (= 2.0 (ev "(aget (doubles (double-array [1.0 2.0])) 1)")))
  (is (= [:cce :cce :cce] (ev "(mapv (fn [f] (try (f) (catch ClassCastException e :cce)))
                                     [(fn [] (doubles [1.0])) (fn [] (floats (double-array 1))) (fn [] (doubles 5))])"))))

(deftest to-array-2d-of-collections
  (is (= [[1 2] [3] []] (ev "(mapv vec (to-array-2d [[1 2] [3] []]))")))
  (is (= :cce (ev "(try (to-array-2d 5) (catch ClassCastException e :cce))"))))

(deftest readers-and-inst
  (is (= [true false] (ev "[(contains? default-data-readers 'inst) (contains? default-data-readers 'nope)]")))
  (is (= [true false] (ev "[(satisfies? Inst #inst \"2020\") (satisfies? Inst 1)]"))))

(deftest iteration-in-the-repl
  (is (= [0 1 2] (ev (str "(vec (" iter "ion (fn [k] (when (< k 3) k)) :initk 0 :kf inc))")))))

(deftest pmap-as-a-value
  (is (= [2 3] (ev (str "(vec (" par "p inc [1 2]))"))))
  (is (= [[2 3]] (ev (str "(mapv (partial " par "p inc) [[1 2]])"))))
  (is (= [5 7] (ev (str "(vec (apply " par "p + [[1 2] [4 5]]))")))))

(deftest compiler-vars
  (is (= [nil nil] (ev "[*compiler-options* *fn-loader*]"))))

;; a namespace made at the REPL knows them too, and its own pmap is its own
(defn- in-new [nm more text]
  (ev (str "(do (ns " nm more ") (let [r (do " text ")] (in-ns 'hi-repl-core-names-test) r))")))

(deftest in-a-namespace-made-at-the-repl
  (is (= [true 1 [0 1] nil] (in-new "made-a" ""
                                    (str "[(let [a (float-array 2)] (identical? a (floats a))) (count (to-array-2d [[1 2]]))
                                           (vec (" iter "ion (fn [k] (when (< k 2) k)) :initk 0 :kf inc)) *compiler-options*]"))))
  (is (= [[2]] (in-new "made-b" "" (str "(mapv (partial " par "p inc) [[1]])")))))

(deftest a-pmap-of-ones-own
  (is (= [:own 1] (ev (str "(do (ns own-p (:refer-clojure :exclude [" par "p])) (defn " par "p [x] [:own x])
                               (let [r (let [f " par "p] (f 1))] (in-ns 'hi-repl-core-names-test) r))")))))

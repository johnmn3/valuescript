;; macro_args_in_loops_test.vs — a macro called inside a loop is handed its arguments as the program wrote them. The loop
;; pass that reads core's names once an entry (analyzer.vs h8-loop-site) renamed them inside macro calls too.
(ns macro-args-in-loops-test
  (:require [clojure.test :refer [deftest is]]
            [clojure.string :as str]))

(defmacro written [s] `(quote ~s))
(defmacro kind [s] (if (= s 'first) :first [:other (str s)]))

(deftest a-macro-of-the-program-sees-the-name
  (let [l (loop [i 0 a []] (if (< i 2) (recur (inc i) (conj a (written odd?) (kind first))) a))
        t (atom [])
        d (atom [])]
    (dotimes [i 2] (swap! t conj (written str)))
    (doseq [i [1]] (swap! d conj (written first)))
    (is (= ['odd? :first 'odd? :first] l))
    (is (= ['str 'str] @t))
    (is (= ['first] @d))))

(deftest an-assertion-prints-the-form-as-written
  (let [o (atom nil)]
    (doseq [xs [[1 2]]]
      (reset! o (try (assert (every? odd? xs)) (catch Throwable e (.getMessage e)))))
    (is (str/includes? @o "(every? odd? xs)"))))

(deftest a-bare-cat-is-a-step
  (let [o (atom [])]
    (doseq [d [[[1 2] [3]] [[4 5]]]]
      (swap! o conj (vec (x>> d cat)) (vec (=>> d cat (map inc)))))
    (is (= [[1 2 3] [2 3 4] [4 5] [5 6]] @o))))

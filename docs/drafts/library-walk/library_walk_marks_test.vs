;; {:vs/auto-walk true / false} in a namespace's ns form: which namespaces build the vector of a `conj` loop in place.
;; An in-place loop of 20,000 makes a few hundred blocks; one that builds a new vector at each conj, more than 80,000.
(ns vs.library-walk-plain)
(defn fill [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) v)))

(ns vs.library-walk-in {:vs/auto-walk true})
(defn fill [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) v)))

(ns library-walk-program)
(defn fill [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) v)))

(ns library-walk-out {:vs/auto-walk false})
(defn fill [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) v)))

(ns library-walk-marks-test
  (:require [clojure.test :refer [deftest is]]))

(defn allocs [f]
  (f)
  (vs.core/start-alloc-tracking)
  (f)
  (reduce + (map :allocs (vs.core/stop-alloc-tracking))))

(deftest every-namespace-answers-the-same
  (let [want (range 20000)]
    (is (= want (vs.library-walk-plain/fill 20000)))
    (is (= want (vs.library-walk-in/fill 20000)))
    (is (= want (library-walk-program/fill 20000)))
    (is (= want (library-walk-out/fill 20000)))))

(deftest a-program-builds-in-place
  (is (< (allocs #(library-walk-program/fill 20000)) 5000)))

(deftest a-vs-library-builds-in-place-only-when-it-asks
  (is (< (allocs #(vs.library-walk-in/fill 20000)) 5000))
  (is (> (allocs #(vs.library-walk-plain/fill 20000)) 20000)))

(deftest a-program-can-opt-out
  (is (> (allocs #(library-walk-out/fill 20000)) 20000)))


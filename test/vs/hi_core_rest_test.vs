;; hi_core_rest_test.vs: clojure.core's functions that cohost.core-rest holds (iteration; pmap as a value), each answer
;; JVM Clojure 1.12.1's. MEASURED before (2026-12-31): a program that named either was refused, "Unable to resolve symbol".
(ns hi-core-rest-test
  (:require [clojure.test :refer [deftest is]]
            ;; two clauses, as the front writes them for a file that names both
            [cohost.core-rest :refer [iteration]] [cohost.core-rest :refer [pmap]]))

(defn pages [k] {:items [k (* 10 k)] :next (when (< k 2) (inc k))})
(defn upto [n] (iteration (fn [k] {:v k :k (when (< k n) (inc k))}) :vf :v :kf :k :initk 0))

(deftest iteration-is-a-seq-of-its-steps
  (is (= [[0 0] [1 10] [2 20]] (vec (iteration pages :vf :items :kf :next :initk 0))))
  (is (= [0 0 1 10 2 20] (into [] cat (iteration pages :vf :items :kf :next :initk 0))))
  (is (= [0 1 2] (take 3 (upto 5))))
  (is (= [1 2 3 4] (map inc (upto 3))))
  (is (= [0 1 4 9] (for [x (upto 3)] (* x x))))
  (is (= [0 1 2] (let [d (atom [])] (doseq [x (upto 2)] (swap! d conj x)) @d)))
  (is (nil? (seq (iteration (fn [_] nil)))))
  (is (= 7 (first (iteration (fn [k] (or k 7)))))))

(deftest iteration-reduces
  (is (= 10 (transduce (map inc) + (upto 3))))
  (is (= 3 (reduce (fn [a x] (if (> x 2) (reduced a) (+ a x))) 0
                   (iteration (fn [k] {:v k :k (inc k)}) :vf :v :kf :k :initk 0)))))

(deftest iteration-steps-when-asked
  (let [n (atom 0)
        it (iteration (fn [k] (swap! n inc) {:v k :k (inc k)}) :vf :v :kf :k :initk 0)]
    (is (= 0 @n))
    (is (= [0] (doall (take 1 it))))
    (is (= 1 @n))))

(deftest pmap-is-a-function
  (is (fn? pmap))
  (is (= [2 3] (apply pmap [inc [1 2]])))
  (is (= [2 3 4] ((partial pmap inc) [1 2 3])))
  (is (= [111 222] (apply pmap [+ [1 2] [10 20] [100 200 300]])))
  (is (= [2 3 4] (pmap inc [1 2 3]))))

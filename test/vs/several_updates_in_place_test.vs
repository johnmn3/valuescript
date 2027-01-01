(ns several-updates-in-place-test
  (:require [clojure.test :refer [deftest is testing]]))

;; a loop or reduce that grows its own collection by one call of several updates answers what the nest of one-update
;; calls answers, whichever way it is compiled
(defrecord Pt [x y])

(deftest several-updates-answer-as-their-nest
  (is (= [0 1 1 2 2 3] (loop [i 0 o []] (if (= i 3) o (recur (inc i) (conj o i (inc i)))))))
  (is (= [0 1 2 1 2 3] (loop [i 0 o []] (if (= i 2) o (recur (inc i) (conj o i (inc i) (+ i 2)))))))
  (is (= [9 0 0 1 1] (loop [i 0 o [9]] (if (= i 2) o (recur (inc i) (conj o i i))))))
  (is (= {0 0 -1 0 1 1 -2 1} (loop [i 0 m {}] (if (= i 2) m (recur (inc i) (assoc m i i (- -1 i) i))))))
  (is (= {0 2 1 2} (loop [i 0 m {}] (if (= i 2) m (recur (inc i) (assoc m i 1 i 2))))) "the last of two equal keys wins")
  (is (= {9 9} (loop [i 0 m {0 0 1 1 10 10 11 11 9 9}] (if (= i 2) m (recur (inc i) (dissoc m i (+ i 10)))))))
  (is (= #{9} (loop [i 0 m #{0 1 10 11 9}] (if (= i 2) m (recur (inc i) (disj m i (+ i 10)))))))
  (is (= #{0 1 2} (loop [i 0 m #{}] (if (= i 2) m (recur (inc i) (conj m i (inc i)))))))
  (is (= [0 0 1 1 2 2] (reduce (fn [o i] (conj o i i)) [] (range 3))))
  (is (= 4000 (count (loop [i 0 o []] (if (= i 2000) o (recur (inc i) (conj o i i))))))))

(deftest an-item-that-reads-the-collection-reads-it-before-the-call
  (is (= [0 0 2 2 4 4] (loop [i 0 o []] (if (= i 3) o (recur (inc i) (conj o (count o) (count o)))))))
  (is (= [:a nil :a nil] (loop [i 0 o []] (if (= i 2) o (recur (inc i) (conj o :a (peek (pop (conj o :z)))))))))
  (is (= {0 0 :n 0} (loop [i 0 m {}] (if (= i 1) m (recur (inc i) (assoc m i (count m) :n (count m)))))))
  (is (= {0 1 1 2 :n 2} (loop [i 0 m {}] (if (= i 2) m (recur (inc i) (assoc m i (inc (get m :n 0)) :n (inc (get m :n 0)))))))))

(deftest order-and-what-is-kept
  (testing "items run left to right, each once"
    (let [log (atom [])
          t (fn [x] (swap! log conj x) x)]
      (is (= [0 10 1 11] (loop [i 0 o []] (if (= i 2) o (recur (inc i) (conj o (t i) (t (+ i 10))))))))
      (is (= [0 10 1 11] @log))))
  (testing "the seed is untouched"
    (let [v [1 2] m {:a 1}]
      (is (= [1 2 0 0 1 1] (loop [i 0 o v] (if (= i 2) o (recur (inc i) (conj o i i))))))
      (is (= {:a 1 0 0 1 1 2 1} (loop [i 0 o m] (if (= i 2) o (recur (inc i) (assoc o i i (inc i) i))))))
      (is (= [1 2] v))
      (is (= {:a 1} m))))
  (testing "a record, a list and nil keep their kind"
    (is (= (->Pt 1 2) (loop [i 0 p (->Pt 0 0)] (if (= i 1) p (recur (inc i) (assoc p :x 1 :y 2))))))
    (is (= '(1 1 0 0) (loop [i 0 o ()] (if (= i 2) o (recur (inc i) (conj o i i))))))
    (is (= '(1 1 0 0) (loop [i 0 o nil] (if (= i 2) o (recur (inc i) (conj o i i)))))))
  (testing "metadata on the seed is carried"
    (is (= {:k 1} (meta (loop [i 0 o (with-meta [] {:k 1})] (if (= i 2) o (recur (inc i) (conj o i i)))))))))

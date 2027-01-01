(ns vec-assoc-guard-test
  "What a loop of assoc over a vector must keep, whichever way the transient vector holds its elements: each element's
   value AND class, the vector the loop started from, the bounds, an element read before a later store. It is the bar for
   docs/drafts/vec-assoc (raw longs in the transient vector): 1.0 and 1N are numbers a long array's store would
   take for 1. Each loop makes several times the vector's length of stores, so a builder that changes its form after n
   stores has changed it."
  (:require [clojure.test :refer [deftest is testing]]))

;; the scoreboard row's loop: i stored at (rem i n), k stores
(defn fill-loop [v n k]
  (loop [i 0 v v] (if (< i k) (recur (inc i) (assoc v (rem i n) i)) v)))

;; the same through the names, then x stored at p, then k more stores past p
(defn fill! [v n k p x]
  (let [t (loop [i 0 t (transient v)] (if (< i k) (recur (inc i) (assoc! t (rem i n) i)) t))
        t (assoc! t p x)]
    (persistent! t)))

(deftest longs-stay-longs
  (doseq [n [1 31 32 33 100 1000]]
    (let [v (vec (range n)) r (fill-loop v n (* 3 n))]
      (is (= (vec (range (* 2 n) (* 3 n))) r))
      (is (= n (count r)))
      (is (every? #(= Long (class %)) r))
      (testing "the vector the loop started from is untouched" (is (= (vec (range n)) v)))))
  (testing "past the box cache, past an int, at a long's ends"
    (doseq [x [-1 -1025 65535 65536 2147483647 2147483648 -2147483649 9007199254740993
               9223372036854775807 -9223372036854775808]]
      (let [r (fill! (vec (range 40)) 40 120 7 x)]
        (is (= x (nth r 7)))
        (is (= Long (class (nth r 7))))
        (is (= 86 (nth r 6)))
        (is (= 88 (nth r 8)))))))

(deftest a-value-that-is-no-long-keeps-its-class
  (doseq [x [1.0 -0.0 2.5 1N 100000000000000000000N 1/2 1.5M nil true \a "s" :k 'q [1] {:a 1} #{1}]]
    (let [r (fill! (vec (range 40)) 40 120 7 x)]
      (is (= (class x) (class (nth r 7))) (pr-str x))
      (is (= (pr-str x) (pr-str (nth r 7))))
      (is (= 86 (nth r 6)))
      (is (= 88 (nth r 8)))
      (is (= 40 (count r)))))
  (testing "one already in the vector, never stored over"
    (doseq [x [1.0 1N nil "s"]]
      (let [r (loop [i 0 v (assoc (vec (range 40)) 39 x)]
                (if (< i 400) (recur (inc i) (assoc v (rem i 39) i)) v))]
        (is (= (class x) (class (nth r 39))) (pr-str x))
        (is (= (pr-str x) (pr-str (nth r 39))))
        (is (= 399 (nth r (rem 399 39))))))))

(deftest mixed-stores-keep-each-class
  (let [r (loop [i 0 v (vec (range 64))]
            (if (< i 1000)
              (recur (inc i) (assoc v (rem i 64) (case (int (rem i 50)) 0 (double i) 1 (bigint i) 2 (str i) i)))
              v))]
    (doseq [p (range 64)]
      (let [i (+ p (* 64 (quot (- 999 p) 64))) x (nth r p)]
        (is (= (pr-str (case (int (rem i 50)) 0 (double i) 1 (bigint i) 2 (str i) i)) (pr-str x)))))))

(deftest an-element-read-lives-past-the-stores-over-it
  (let [v (mapv #(+ 5000000000 %) (range 50))
        out (loop [i 0 t (transient v) seen []]
              (if (< i 500)
                (let [x (nth t (rem i 50))]
                  (recur (inc i) (assoc! t (rem i 50) (+ 7000000000 i)) (if (< (rem i 100) 50) (conj seen x) seen)))
                [seen (persistent! t)]))]
    (is (= (vec (range 7000000450 7000000500)) (second out)))
    (is (= (into v (mapcat #(range (+ 7000000000 (* 100 %) 50) (+ 7000000000 (* 100 %) 100)) (range 4))) (first out)))
    (is (= 5000000049 (peek v)))))

(deftest other-writes-between
  (testing "index = count appends; conj! and pop! between stores"
    (let [r (persistent!
              (loop [i 0 t (transient (vec (range 40)))]
                (if (< i 400)
                  (recur (inc i)
                         (cond (= 0 (rem i 97)) (conj! t (* 1.0 i))
                               (= 0 (rem i 101)) (pop! t)
                               (= 0 (rem i 103)) (assoc! t (count t) i)
                               :else (assoc! t (rem i 40) i)))
                  t)))]
      (is (= 40 (count (subvec r 0 40))))
      (is (= 399 (nth r 39)))
      (is (= [0.0 103 206 309 388.0] (vec (drop 40 r))))))
  (testing "out of bounds throws and the vector is whole"
    (let [v (fill-loop (vec (range 40)) 40 200)]
      (is (thrown? IndexOutOfBoundsException (assoc v 41 1)))
      (is (thrown? IndexOutOfBoundsException (assoc! (transient v) 41 1)))
      (is (thrown? IndexOutOfBoundsException (assoc v -1 1)))
      (is (= (vec (range 160 200)) v))))
  (testing "a transient is spent once persistent"
    (let [t (transient (vec (range 40)))]
      (dotimes [i 200] (assoc! t (rem i 40) i))
      (is (= (vec (range 160 200)) (persistent! t)))
      (is (thrown? IllegalAccessError (assoc! t 0 1))))))

(deftest arrays-are-not-touched
  (let [a (long-array (range 40)) v (vec a)]
    (is (= (vec (range 40)) v))
    (aset a 0 9)
    (is (= 9 (aget a 0)))
    (is (= 0 (nth v 0)))
    (is (= (vec (range 160 200)) (fill-loop v 40 200)))
    (is (= 9 (aget a 0)))
    (is (= [9 1 2] (vec (take 3 (seq a)))))))

(deftest threads-share-the-source
  (let [v (vec (range 200))
        rs (mapv deref (mapv (fn [k] (future (loop [i 0 v v] (if (< i 2000) (recur (inc i) (assoc v (rem i 200) (+ k i))) v))))
                             (range 0 8000 1000)))]
    (is (= (vec (range 200)) v))
    (doseq [k (range 8)]
      (is (= (vec (range (+ 1800 (* 1000 k)) (+ 2000 (* 1000 k)))) (nth rs k))))))
